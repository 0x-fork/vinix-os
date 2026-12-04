// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import strings

struct Selection {
	class      string
	method     string
	parameters string
	result     u8
}

fn selection(text string) !Selection {
	separator := text.index(';->') or { return error('expected Lpackage/Class;->method(II)I') }
	class := text[..separator + 1]
	method := text[separator + 3..]
	open := method.index('(') or { return error('missing parameter descriptor in ${text}') }
	close := method.last_index(')') or { return error('missing result descriptor in ${text}') }
	if class.len <= 2 || !class.starts_with('L') || open == 0 || close <= open || close != method.len - 2 {
		return error('expected Lpackage/Class;->method(II)I, got ${text}')
	}
	name := method[..open]
	parameters := method[open + 1..close]
	result := method[close + 1]
	parts := class[1..class.len - 1].split('/')
	if !identifier(name) || parts.any(!identifier(it))
		|| parameters.len > 16 || !parameters.bytes().all(it in integer_types)
		|| result !in integer_types {
		return error('expected ASCII names and up to 16 single-register integer parameters and an integer result: ${text}')
	}
	return Selection{ class: class, method: method, parameters: parameters, result: result }
}

fn identifier(name string) bool {
	return name.len > 0 && !name[0].is_digit()
		&& name.bytes().all(it.is_alnum() || it in [`_`, `$`])
}

fn jni_escape(text string) string {
	mut escaped := strings.new_builder(text.len)
	for b in text.bytes() {
		match b {
			`/` { escaped.write_u8(`_`) }
			`_` { escaped.write_string('_1') }
			`$` { escaped.write_string('_00024') }
			else { escaped.write_u8(b) }
		}
	}
	return escaped.str()
}

fn (s Selection) jni_name() string {
	class := s.class[1..s.class.len - 1]
	name := s.method.all_before('(')
	return 'Java_${jni_escape(class)}_${jni_escape(name)}__${s.parameters}'
}

fn loader(library string) []string {
	return [
		'    const-string/jumbo v0, "${library}"',
		'    invoke-static {v0}, Ljava/lang/System;->loadLibrary(Ljava/lang/String;)V',
	]
}

fn add_load_to_initializer(body []string, library string) ![]string {
	mut out := []string{cap: body.len + 2}
	mut inserted := false
	for line in body {
		words := line.trim_space().fields()
		if !inserted && words.len >= 2 && words[0] in ['.locals', '.registers'] {
			count := if words[1] == '0' { '1' } else { words[1] }
			out << '    ${words[0]} ${count}'
			out << loader(library)
			inserted = true
		} else {
			out << line
		}
	}
	if !inserted { return error('class initializer has no register declaration') }
	return out
}

struct ClassEdit {
	smali     string
	functions map[int]string
}

fn translate_class(source string, selections []Selection, indices []int, library string) !ClassEdit {
	lines := source.split('\n')
	mut pos := 0
	mut out := strings.new_builder(source.len)
	mut functions := map[int]string{}
	mut has_initializer := false
	for pos < lines.len {
		line := lines[pos]
		words := line.trim_space().fields()
		if words.len > 0 && words[0] == '.class'
			&& (words.last() != selections[indices[0]].class || 'interface' in words) {
			return error('expected a concrete class ${selections[indices[0]].class}')
		}
		if words.len < 2 || words[0] != '.method' {
			out.writeln(line)
			pos++
			continue
		}
		start := pos
		pos++
		for pos < lines.len && lines[pos].trim_space() != '.end method' { pos++ }
		if pos == lines.len { return error('unterminated method ${line}') }
		body := lines[start + 1..pos]
		method := words.last()
		flags := words[1..words.len - 1]
		mut translated := false
		for index in indices {
			selected := selections[index]
			if selected.method != method { continue }
			if index in functions { return error('duplicate method ${method}') }
			if 'static' !in flags || flags.any(it !in ['public', 'protected', 'private', 'static',
				'final', 'synthetic', 'bridge']) {
				return error('${selected.class}->${method} requires an ordinary static method')
			}
			functions[index] = lower(body, selected.parameters, selected.result, selected.jni_name(), index) or {
				return error('${selected.class}->${method}: ${err}')
			}
			out.writeln('.method ${flags.join(' ')} native ${method}')
			translated = true
			break
		}
		if !translated {
			out.writeln(line)
			if method == '<clinit>()V' {
				has_initializer = true
				for kept in add_load_to_initializer(body, library)! { out.writeln(kept) }
			} else {
				for kept in body { out.writeln(kept) }
			}
		}
		out.writeln(lines[pos])
		pos++
	}
	if functions.len != indices.len {
		missing := indices.filter(it !in functions).map(selections[it].method)
		return error('method(s) not found in ${selections[indices[0]].class}: ${missing.join(', ')}')
	}
	if !has_initializer {
		out.writeln('.method static constructor <clinit>()V')
		out.writeln('    .locals 1')
		for line in loader(library) { out.writeln(line) }
		out.writeln('    return-void')
		out.writeln('.end method')
	}
	return ClassEdit{ smali: out.str(), functions: functions }
}
