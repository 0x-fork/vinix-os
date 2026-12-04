// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import os

const upstream_sha256 = '7074ffa7f9dd238019db3e833018c8bc2a01e7a1bcec9d8e413a066f79199bf9'
const method = 'Lcom/tetris/TetrisUltra$V;->bit(SII)Z'
const constructor = '.method public constructor <init>(Landroid/content/Context;)V\n    .registers 5'
const rng = 'invoke-direct {v1}, Ljava/util/Random;-><init>()V'
const catch_exception = '.catch Ljava/lang/Exception; {:try_start_0 .. :try_end_21} :catch_22'
const callback = r'    invoke-virtual {p0}, Landroid/view/SurfaceView;->getHolder()Landroid/view/SurfaceHolder;

    move-result-object v1

    invoke-interface {v1, p0}, Landroid/view/SurfaceHolder;->addCallback(Landroid/view/SurfaceHolder$Callback;)V

'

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

fn controlled_source(source string) !string {
	for needle in [constructor, rng, catch_exception, callback] {
		if source.count(needle) != 1 { return error('unexpected LowBlocks bytecode at ${needle}') }
	}
	// Add two constructor locals for a fixed Random seed. The published
	// constructor refers to its arguments through p0 and p1.
	seeded := source.replace(constructor, constructor.replace('.registers 5', '.registers 7'))
		.replace(rng, 'const-wide/16 v2, 0x2a\n\n    invoke-direct {v1, v2, v3}, Ljava/util/Random;-><init>(J)V')
	// Send missing Android audio JNI to the game's existing silent fallback.
	silent := seeded.replace(catch_exception,
		catch_exception + '\n    .catch Ljava/lang/UnsatisfiedLinkError; {:try_start_0 .. :try_end_21} :catch_22')
	return view_renderer(fixed_start_prompt(silent)!)!
}

fn fixed_start_prompt(source string) !string {
	start := source.index('.method public drawStart(Landroid/graphics/Canvas;II)V\n') or {
		return error('missing drawStart method')
	}
	end := start + (source[start..].index('\n.end method') or { return error('unterminated drawStart method') })
	body := source[start..end]
	clock := 'invoke-static {}, Ljava/lang/System;->currentTimeMillis()J\n\n    move-result-wide v0'
	if body.count(clock) != 1 { return error('unexpected drawStart clock') }
	// Keep the blinking start prompt visible at the sampled checkpoint.
	return source[..start] + body.replace(clock, 'const-wide/16 v0, 0x0') + source[end..]
}

// Invoke the published drawing body from View.onDraw. Only the fixture
// bypasses SurfaceHolder's unsupported Java snapshot JNI and gravity timer.
fn view_renderer(source string) !string {
	draw_start := source.index('.method public draw()V\n') or { return error('missing draw method') }
	draw_end := draw_start + (source[draw_start..].index('\n.end method') or {
		return error('unterminated draw method')
	})
	draw := source[draw_start..draw_end]
	if !draw.contains(':try_start_18\n') || !draw.contains(':try_end_a0\n') {
		return error('unexpected SurfaceHolder drawing wrapper')
	}
	// WS uses a window canvas without a backing Java Bitmap. Read the same
	// viewport dimensions from the laid-out View.
	drawing := draw.all_after_first(':try_start_18\n').all_before('    :try_end_a0')
		.replace('{v9}, Landroid/graphics/Canvas;->getWidth()I',
			'{v1}, Landroid/view/View;->getWidth()I')
		.replace('{v9}, Landroid/graphics/Canvas;->getHeight()I',
			'{v1}, Landroid/view/View;->getHeight()I')
	touch_start := source.index('.method public onTouchEvent(Landroid/view/MotionEvent;)Z\n') or {
		return error('missing touch method')
	}
	touch_end := touch_start + (source[touch_start..].index('\n.end method') or {
		return error('unterminated touch method')
	})
	touch := source[touch_start..touch_end]
	if touch.count('    return v6') == 0 { return error('missing touch return') }
	on_draw := '.method protected onDraw(Landroid/graphics/Canvas;)V\n    .registers 21\n\n' +
		'    move-object/from16 v1, p0\n    move-object/from16 v9, p1\n\n' +
		drawing + '    return-void'
	on_touch := touch.replace('    return v6',
		'    invoke-virtual/range {p0 .. p0}, Landroid/view/View;->invalidate()V\n    return v6')
	return (source[..draw_start] + on_draw + source[draw_end..touch_start] + on_touch +
		source[touch_end..]).replace(callback, '').replace('Landroid/view/SurfaceView;', 'Landroid/view/View;')
}

fn build(out string, apk string, tool string, sdk string, smali string, java string) ! {
	if sha256.sum(os.read_bytes(apk)!).hex() != upstream_sha256 {
		return error('LowBlocks APK does not match the pinned build')
	}
	os.mkdir(out)!
	os.cp(apk, out + '/upstream.apk')!
	run(['unzip', '-q', 'upstream.apk', 'classes.dex'], out)!
	run([java, '-cp', smali + '/*', 'org.jf.baksmali.Main', 'disassemble', '--api', '28', '-o',
		'smali', 'classes.dex'], out)!
	path := out + '/smali/com/tetris/TetrisUltra$V.smali'
	os.write_file(path, controlled_source(os.read_file(path)!)!)!
	run([java, '-cp', smali + '/*', 'org.jf.smali.Main', 'assemble', '--api', '28', 'smali', '-o',
		'classes.dex'], out)!
	os.cp(apk, out + '/unsigned.apk')!
	run(['zip', '-q0X', 'unsigned.apk', 'classes.dex'], out)!
	run([sdk + '/zipalign', '-f', '4', 'unsigned.apk', 'aligned.apk'], out)!
	run([os.join_path(os.dir(java), 'keytool'), '-genkeypair', '-keystore', 'fixture.p12', '-storepass',
		'android', '-keypass', 'android', '-alias', 'fixture', '-keyalg', 'RSA', '-keysize', '2048',
		'-validity', '30', '-dname', 'CN=Vinix LowBlocks test'], out)!
	signer := sdk + '/lib/apksigner.jar'
	sign := [java, '-jar', signer, 'sign', '--ks', 'fixture.p12', '--ks-key-alias', 'fixture',
		'--ks-pass', 'pass:android', '--key-pass', 'pass:android']
	run([...sign, '--out', 'original.apk', 'aligned.apk'], out)!
	os.setenv('ART2V_SMALI', smali, true)
	os.setenv('ART2V_JAVA', java, true)
	os.setenv('ART2V_ZIPALIGN', sdk + '/zipalign', true)
	run([tool, 'translate', 'original.apk', 'translation', method], out)!
	run([tool, 'build', 'original.apk', 'translation'], out)!
	run([...sign, '--out', 'translated.apk', 'translation/translated-unsigned.apk'], out)!
	for variant in ['original.apk', 'translated.apk'] {
		run([java, '-jar', signer, 'verify', '--print-certs', variant], out)!
		run([sdk + '/zipalign', '-c', '-P', '16', '4', variant], out)!
	}
}

fn main() {
	if os.args.len != 7 {
		eprintln('usage: lowblocks-fixture NEW_OUTPUT_DIR LOWBLOCKS_APK ART2V ANDROID_BUILD_TOOLS SMALI_JARS JAVA')
		exit(2)
	}
	args := os.args[1..].map(os.abs_path(it))
	build(args[0], args[1], args[2], args[3], args[4], args[5]) or {
		eprintln(err)
		exit(1)
	}
}
