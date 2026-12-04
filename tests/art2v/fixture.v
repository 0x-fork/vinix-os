// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

const manifest = '<?xml version="1.0"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.vinix.art2vprobe">
    <uses-sdk android:minSdkVersion="23" android:targetSdkVersion="28"/>
    <application android:label="art2v pixel probe" android:theme="@android:style/Theme.Material.Light.NoActionBar" android:extractNativeLibs="true">
        <activity android:name=".Main" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
'

const activity = r'.class public Lorg/vinix/art2vprobe/Main;
.super Landroid/app/Activity;

.method public constructor <init>()V
    .locals 0
    invoke-direct {p0}, Landroid/app/Activity;-><init>()V
    return-void
.end method

.method protected onCreate(Landroid/os/Bundle;)V
    .locals 8
    invoke-super {p0, p1}, Landroid/app/Activity;->onCreate(Landroid/os/Bundle;)V
    # Warm class initialization and library loading before measuring the loop.
    const/4 v0, 0x1
    invoke-static {v0, v0}, Lorg/vinix/art2vprobe/Kernel;->mix(II)I
    new-instance v7, Landroid/view/View;
    invoke-direct {v7, p0}, Landroid/view/View;-><init>(Landroid/content/Context;)V
    const v0, 0x5d11214
    const v1, 0x800000
    invoke-static {}, Ljava/lang/System;->nanoTime()J
    move-result-wide v2
    invoke-static {v0, v1}, Lorg/vinix/art2vprobe/Kernel;->mix(II)I
    move-result v0
    invoke-static {}, Ljava/lang/System;->nanoTime()J
    move-result-wide v4
    sub-long/2addr v4, v2
    sget-object v1, Ljava/lang/System;->out:Ljava/io/PrintStream;
    new-instance v6, Ljava/lang/StringBuilder;
    invoke-direct {v6}, Ljava/lang/StringBuilder;-><init>()V
    const-string v2, "ART2V-COMPUTE-NS="
    invoke-virtual {v6, v2}, Ljava/lang/StringBuilder;->append(Ljava/lang/String;)Ljava/lang/StringBuilder;
    invoke-virtual {v6, v4, v5}, Ljava/lang/StringBuilder;->append(J)Ljava/lang/StringBuilder;
    invoke-virtual {v6}, Ljava/lang/StringBuilder;->toString()Ljava/lang/String;
    move-result-object v2
    invoke-virtual {v1, v2}, Ljava/io/PrintStream;->println(Ljava/lang/String;)V
    and-int/lit8 v1, v0, 0x7f
    const v2, -0xdb9740
    or-int/2addr v1, v2
    invoke-virtual {v7, v1}, Landroid/view/View;->setBackgroundColor(I)V
    invoke-virtual {p0, v7}, Landroid/app/Activity;->setContentView(Landroid/view/View;)V
    return-void
.end method
'

const kernel = r'.class public final Lorg/vinix/art2vprobe/Kernel;
.super Ljava/lang/Object;

.method static constructor <clinit>()V
    .locals 0
    return-void
.end method

.method public static mix(II)I
    .locals 1
    if-lez p1, :done
:loop
    shl-int/lit8 v0, p0, 0xd
    xor-int/2addr p0, v0
    ushr-int/lit8 v0, p0, 0x11
    xor-int/2addr p0, v0
    shl-int/lit8 v0, p0, 0x5
    xor-int/2addr p0, v0
    add-int/lit8 p1, p1, -0x1
    if-gtz p1, :loop
:done
    return p0
.end method
'

const method = 'Lorg/vinix/art2vprobe/Kernel;->mix(II)I'

fn run(args []string, directory string) ! {
	mut child := os.new_process(args[0])
	child.set_args(args[1..])
	child.set_work_folder(directory)
	child.wait()
	defer { child.close() }
	if child.code != 0 {
		return error('${args.join(' ')} failed (exit ${child.code})')
	}
}

fn build(out string, tool string, build_tools string, android_jar string, smali string, java string) ! {
	os.mkdir(out)!
	os.mkdir(out + '/smali')!
	os.write_file(out + '/AndroidManifest.xml', manifest)!
	os.write_file(out + '/smali/Main.smali', activity)!
	os.write_file(out + '/smali/Kernel.smali', kernel)!
	run([java, '-cp', smali + '/*', 'org.jf.smali.Main', 'assemble', 'smali', '-o', 'classes.dex'], out)!
	run([build_tools + '/aapt2', 'link', '-I', android_jar, '--manifest', 'AndroidManifest.xml',
		'-o', 'original-unsigned.apk'], out)!
	run(['zip', '-q0X', 'original-unsigned.apk', 'classes.dex'], out)!
	run([build_tools + '/zipalign', '-P', '16', '4', 'original-unsigned.apk', 'original-aligned.apk'], out)!
	run([os.join_path(os.dir(java), 'keytool'), '-genkeypair', '-keystore', 'fixture.p12', '-storepass',
		'android', '-keypass', 'android', '-alias', 'fixture', '-keyalg', 'RSA', '-keysize', '2048',
		'-validity', '30', '-dname', 'CN=Vinix art2v test'], out)!
	signer := build_tools + '/lib/apksigner.jar'
	sign := [java, '-jar', signer, 'sign', '--ks', 'fixture.p12', '--ks-key-alias', 'fixture',
		'--ks-pass', 'pass:android', '--key-pass', 'pass:android']
	run([...sign, '--out', 'original.apk', 'original-aligned.apk'], out)!
	os.setenv('ART2V_SMALI', smali, true)
	os.setenv('ART2V_JAVA', java, true)
	os.setenv('ART2V_ZIPALIGN', build_tools + '/zipalign', true)
	run([tool, 'translate', 'original.apk', 'translation', method], out)!
	run([tool, 'build', 'original.apk', 'translation'], out)!
	run([...sign, '--out', 'translated.apk', 'translation/translated-unsigned.apk'], out)!
	for apk in ['original.apk', 'translated.apk'] {
		run([java, '-jar', signer, 'verify', '--print-certs', apk], out)!
		run([build_tools + '/zipalign', '-c', '-P', '16', '4', apk], out)!
	}
}

fn main() {
	if os.args.len != 7 {
		eprintln('usage: fixture NEW_OUTPUT_DIR ART2V ANDROID_BUILD_TOOLS ANDROID_JAR SMALI_JARS JAVA')
		exit(2)
	}
	args := os.args[1..].map(os.abs_path(it))
	build(args[0], args[1], args[2], args[3], args[4], args[5]) or {
		eprintln(err)
		exit(1)
	}
}
