// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

fn test_lowers_dalvik_integer_widths_and_branches() {
	body := [
		'.registers 4',
		'const/high16 v0, -0x80000000',
		'add-int/2addr v0, p0',
		'if-ltz v0, :shift',
		'rsub-int v0, v0, 0x1234',
		'goto :finish',
		':shift',
		'ushr-int/lit8 v0, v0, 0x3f',
		':finish',
		'int-to-short v1, v0',
		'return v1',
	]
	source := lower(body, 'I', `I`, 'Java_example_C_test__I', 0) or { panic(err) }
	assert source.contains('u32(2147483648)')
	assert source.contains('if i32(r0) < 0')
	assert source.contains('u32(4660) - r0')
	assert source.contains('r0 >> (u32(63) & 31)')
	assert source.contains('u32(i16(r0))')
	assert source.contains('\tr3 := u32(a0)')
}

fn test_rejects_invalid_control_flow_and_unsupported_operations() {
	for body in [
		['.locals 1', 'if-lez p0, :join', 'const/4 v0, 0x1', ':join', 'return v0'],
		['.locals 1', 'goto :end', 'return p0', ':end'],
		['.locals 0', 'move v2, p0', 'return p0'],
		['.locals 0', 'div-int p0, p0, p0', 'return p0'],
		['.locals 0', 'nop'],
	] {
		if result := lower(body, 'I', `I`, 'Java_example_C_test__I', 0) {
			assert false, result
		}
	}
}

fn test_generated_source_compiles_with_prod() {
	body := ['.locals 1', 'const/4 v0, 0x3', 'return p0']
	source := lower(body, 'II', `I`, 'Java_example_C_test__II', 0) or { panic(err) }
	selected := selection('Lexample/Inner$Piece;->isSet(SI)Z') or { panic(err) }
	narrow := lower(['.locals 0', 'shr-int/2addr p0, p1', 'and-int/lit8 p0, p0, 1', 'return p0'],
		selected.parameters, selected.result, selected.jni_name(), 1) or { panic(err) }
	assert narrow.contains('Java_example_Inner_00024Piece_isSet__SI')
	assert narrow.contains('a0 i16, a1 i32) u8')
	assert narrow.contains('return u8(r0 != 0)')
	dir := os.join_path(os.vtmp_dir(), 'art2v-prod-${os.getpid()}')
	os.mkdir_all(dir) or { panic(err) }
	defer { os.rmdir_all(dir) or {} }
	path := os.join_path(dir, 'translated.v')
	os.write_file(path, 'module main\n\n' + source + '\n' + narrow) or { panic(err) }
	result := os.exec([@VEXE, '-prod', '-shared', '-no-builtin', '-no-closures', '-gc', 'none',
		'-o', os.join_path(dir, 'translated.c'), path])
	assert result.exit_code == 0, result.output
}

fn test_edits_selected_overload_and_loads_before_existing_initializer() {
	selected := selection('Lexample/a_b$C;->calc_x(II)I') or { panic(err) }
	assert selected.jni_name() == 'Java_example_a_1b_00024C_calc_1x__II'
	source := r'.class public Lexample/a_b$C;
.super Ljava/lang/Object;
.method static constructor <clinit>()V
    .registers 0
    return-void
.end method
.method public static calc_x(I)I
    .locals 0
    return p0
.end method
.method public static calc_x(II)I
    .locals 0
    add-int/2addr p0, p1
    return p0
.end method
'
	edit := translate_class(source, [selected], [0], 'art2v_fixture') or { panic(err) }
	assert edit.smali.contains('.registers 1\n    const-string/jumbo v0, "art2v_fixture"')
	assert edit.smali.count('<clinit>()V') == 1
	assert edit.smali.contains('calc_x(I)I\n    .locals 0\n    return p0')
	assert edit.smali.contains('static native calc_x(II)I\n.end method')
	assert !edit.smali.contains('add-int/2addr')
	assert edit.functions[0].contains(selected.jni_name())
}
