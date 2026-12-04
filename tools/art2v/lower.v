// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import strconv
import strings

const integer_types = {
	`Z`: 'u8'
	`B`: 'i8'
	`S`: 'i16'
	`C`: 'u16'
	`I`: 'i32'
}

const operators = {
	'add':  '+'
	'sub':  '-'
	'rsub': '-'
	'mul':  '*'
	'and':  '&'
	'or':   '|'
	'xor':  '^'
	'shl':  '<<'
	'shr':  '>>'
	'ushr': '>>'
}

const comparisons = {
	'eq': '=='
	'ne': '!='
	'lt': '<'
	'ge': '>='
	'gt': '>'
	'le': '<='
}

struct Instruction {
	code          string
	read          u64
	write         u64
	target        string
	falls_through bool = true
}

struct Frame {
	size   int
	params int
	result u8
}

fn (f Frame) reg(token string) !int {
	if token.len < 2 || token[0] !in [`v`, `p`] || !token[1..].bytes().all(it.is_digit()) {
		return error('expected a register, got ${token}')
	}
	raw := strconv.atoi(token[1..])!
	offset := if token[0] == `p` { f.size - f.params } else { 0 }
	if raw >= f.size - offset {
		return error('register out of range: ${token}')
	}
	return raw + offset
}

fn literal(token string) !u32 {
	value := strconv.parse_int(token, 0, 64)!
	if value < -2147483648 || value > 2147483647 {
		return error('expected a signed DEX int literal, got ${token}')
	}
	return u32(value)
}

fn (f Frame) decode(line string) !Instruction {
	op := line.fields()[0]
	operands := line[op.len..].trim_space().split(',').map(it.trim_space())
	match op {
		'nop' {
			if operands == [''] { return Instruction{} }
		}
		'return' {
			if operands.len == 1 {
				r := f.reg(operands[0])!
				value := if f.result == `Z` { 'r${r} != 0' } else { 'r${r}' }
				return Instruction{
					code:          'return ${integer_types[f.result]}(${value})'
					read:          u64(1) << r
					falls_through: false
				}
			}
		}
		'goto', 'goto/16', 'goto/32' {
			if operands.len == 1 && operands[0].starts_with(':') {
				return Instruction{
					code:          'unsafe { goto @TARGET }'
					target:        operands[0]
					falls_through: false
				}
			}
		}
		'const/4', 'const/16', 'const', 'const/high16' {
			if operands.len == 2 {
				dst := f.reg(operands[0])!
				value := literal(operands[1])!
				return Instruction{ code: 'r${dst} = u32(${value})', write: u64(1) << dst }
			}
		}
		'move', 'move/from16', 'move/16', 'neg-int', 'not-int',
		'int-to-byte', 'int-to-char', 'int-to-short' {
			if operands.len == 2 {
				dst := f.reg(operands[0])!
				src := f.reg(operands[1])!
				value := match op {
					'neg-int' { 'u32(0) - r${src}' }
					'not-int' { '~r${src}' }
					'int-to-byte' { 'u32(i8(r${src}))' }
					'int-to-char' { 'u32(u16(r${src}))' }
					'int-to-short' { 'u32(i16(r${src}))' }
					else { 'r${src}' }
				}
				return Instruction{
					code:  'r${dst} = ${value}'
					read:  u64(1) << src
					write: u64(1) << dst
				}
			}
		}
		else {
			if op.starts_with('if-') { return f.branch(op[3..], operands) }
			if op.all_before('/').ends_with('-int') {
				return f.binary_op(op, operands)
			}
		}
	}
	return error('unsupported instruction: ${line}')
}

fn (f Frame) branch(kind string, operands []string) !Instruction {
	zero := kind.ends_with('z')
	comparator := if zero { kind[..kind.len - 1] } else { kind }
	comparison := comparisons[comparator] or { return error('unsupported branch if-${kind}') }
	if operands.len != (if zero { 2 } else { 3 }) || !operands.last().starts_with(':') {
		return error('wrong number of branch operands')
	}
	left := f.reg(operands[0])!
	mut read := u64(1) << left
	right := if zero {
		'0'
	} else {
		reg := f.reg(operands[1])!
		read |= u64(1) << reg
		'i32(r${reg})'
	}
	return Instruction{
		code:   'if i32(r${left}) ${comparison} ${right} { unsafe { goto @TARGET } }'
		read:   read
		target: operands.last()
	}
}

fn (f Frame) binary_op(op string, operands []string) !Instruction {
	kind := op.all_before('-')
	symbol := operators[kind] or { return error('unsupported arithmetic instruction: ${op}') }
	form := if slash := op.index('/') { op[slash + 1..] } else { '' }
	two := form == '2addr'
	has_literal := form in ['lit8', 'lit16'] || op == 'rsub-int'
	if (form !in ['', '2addr', 'lit8', 'lit16']) || operands.len != if two { 2 } else { 3 } {
		return error('unsupported arithmetic operands: ${op}')
	}
	dst := f.reg(operands[0])!
	left := if two { dst } else { f.reg(operands[1])! }
	mut read := u64(1) << left
	right := if has_literal {
		'u32(${literal(operands[2])!})'
	} else {
		reg := f.reg(operands.last())!
		read |= u64(1) << reg
		'r${reg}'
	}
	value := match kind {
		'rsub' { '${right} - r${left}' }
		'shl', 'ushr' { 'r${left} ${symbol} (${right} & 31)' }
		'shr' { 'u32(i32(r${left}) >> (${right} & 31))' }
		else { 'r${left} ${symbol} ${right}' }
	}
	return Instruction{ code: 'r${dst} = ${value}', read: read, write: u64(1) << dst }
}

struct Flow {
mut:
	seen        bool
	initialized u64
}

// Join predecessor register states by intersection, including loop back edges.
fn validate_flow(instructions []Instruction, targets []int, entry u64) ![]Flow {
	mut flow := []Flow{len: instructions.len}
	flow[0] = Flow{ seen: true, initialized: entry }
	mut pending := [0]
	for pending.len > 0 {
		pc := pending.pop()
		inst := instructions[pc]
		state := flow[pc].initialized | inst.write
		mut next := []int{cap: 2}
		if inst.falls_through { next << pc + 1 }
		if targets[pc] >= 0 { next << targets[pc] }
		for successor in next {
			if successor >= instructions.len {
				return error('reachable fallthrough past end of method')
			}
			initialized := if flow[successor].seen {
				flow[successor].initialized & state
			} else {
				state
			}
			if !flow[successor].seen || flow[successor].initialized != initialized {
				flow[successor] = Flow{ seen: true, initialized: initialized }
				pending << successor
			}
		}
	}
	mut returns := false
	for pc, inst in instructions {
		if !flow[pc].seen { continue }
		if inst.read & ~flow[pc].initialized != 0 {
			return error('read of uninitialized register at instruction ${pc}')
		}
		returns = returns || inst.code.starts_with('return ')
	}
	if !returns { return error('method has no reachable return') }
	return flow
}

fn lower(body []string, parameters string, result u8, symbol string, index int) !string {
	params := parameters.len
	mut frame := Frame{ params: params, size: -1, result: result }
	mut instructions := []Instruction{}
	mut labels := map[string]int{}
	for source in body {
		line := source.all_before('#').trim_space()
		if line == '' { continue }
		if line.starts_with(':') {
			if line in labels { return error('duplicate branch label ${line}') }
			labels[line] = instructions.len
			continue
		}
		words := line.fields()
		if words[0] in ['.locals', '.registers'] {
			if frame.size >= 0 || words.len != 2 { return error('invalid register declaration') }
			count := strconv.atoi(words[1])!
			if count < 0 || count > 64 { return error('register count out of range') }
			size := if words[0] == '.locals' { count + params } else { count }
			if size < params || size > 64 { return error('register count out of range') }
			frame = Frame{ size: size, params: params, result: result }
			continue
		}
		if words[0] in ['.line', '.local', '.param', '.prologue', '.epilogue', '.restart']
			|| line == '.end local' || line.starts_with('.end local ') || line == '.end param' {
			continue
		}
		if frame.size < 0 { return error('missing register declaration') }
		instructions << frame.decode(line)!
	}
	if instructions.len == 0 { return error('method has no translated instructions') }

	mut targets := []int{cap: instructions.len}
	for inst in instructions {
		if inst.target == '' {
			targets << -1
			continue
		}
		target := labels[inst.target] or { return error('unknown branch label ${inst.target}') }
		if target >= instructions.len { return error('branch past end of method') }
		targets << target
	}
	mut entry := u64(0)
	for reg in frame.size - params .. frame.size { entry |= u64(1) << reg }
	flow := validate_flow(instructions, targets, entry)!
	mut read := u64(0)
	mut written := u64(0)
	mut labels_used := map[int]bool{}
	for pc, inst in instructions {
		if !flow[pc].seen { continue }
		read |= inst.read
		written |= inst.write
		if targets[pc] >= 0 { labels_used[targets[pc]] = true }
	}
	used := read | written

	mut out := strings.new_builder(2048)
	out.writeln("@[export: '${symbol}']")
	mut args := ['_env voidptr', '_class voidptr']
	for param in 0 .. params {
		reg := frame.size - params + param
		name := if used & (u64(1) << reg) != 0 { 'a${param}' } else { '_a${param}' }
		args << '${name} ${integer_types[parameters[param]]}'
	}
	out.writeln('fn art2v_${index}(${args.join(', ')}) ${integer_types[result]} {')
	for reg in 0 .. frame.size {
		bit := u64(1) << reg
		if used & bit == 0 { continue }
		value := if reg < frame.size - params { '0' } else { 'a${reg - frame.size + params}' }
		mutability := if written & bit != 0 { 'mut ' } else { '' }
		out.writeln('\t${mutability}r${reg} := u32(${value})')
		if read & bit == 0 { out.writeln('\t_ = r${reg}') }
	}
	for pc, inst in instructions {
		if !flow[pc].seen { continue }
		if pc in labels_used { out.writeln('\tdex_${pc}:') }
		if inst.code != '' {
			out.writeln('\t' + inst.code.replace('@TARGET', 'dex_${targets[pc]}'))
		}
	}
	out.writeln('}')
	return out.str()
}
