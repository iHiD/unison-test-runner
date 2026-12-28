# Prints a copy of a Unison file that sends the lines it runs and the variables it sets:
#
#   awk -f lines.awk main.u > traced.u
#
# A compiled Unison program keeps no line numbers, so the copy can have new lines.
# Before each statement of a block, on a line of its own, the copy has `_ = Worlds.line 7`, with the statement's line.
# After a statement that binds `x`, it has `_ = Worlds.var 7 "x" x`.
# At the start of a function's body, it has one `Worlds.var` for each parameter, with the line of the definition.
#
# The script reads the layout of the code, and not its meaning.
# If it gets the layout wrong, the copy doesn't compile, and the build uses the program as it was written.
#
# A top-level value without parameters runs while the build adds it, so the script leaves its body alone,
# apart from the code inside a `do` in it, which runs when the program runs.

{ lines[++count] = $0 }

END {
	scan()
	sp = 0
	pending = ""
	for (n = 1; n <= count; n++) {
		out[n] = lines[n]
		if (inside[n] || code[n] ~ /^[ \t]*$/) continue

		ind = indent(code[n])
		while (sp > 0 && ind < bind[sp]) sp--

		if (pending != "") {
			if (ind > pendingOver) push(ind, pending, pendingParams, pendingLine, pendingArms)
			pending = ""
		}

		if (ind == 0) {
			sp = 0
			topLevel(n)
			continue
		}
		if (sp == 0) continue

		if (ind == bind[sp]) {
			if (btype[sp] == "arms") arm(n)
			else if (btype[sp] != "stmt") {}
			else if (!continues(n)) statement(n)
			else if (code[n] ~ /^ *else( |$)/) branch(n)
		}
		opener(n)
	}
	for (n = 1; n <= count; n++) print out[n]
}

# Fills code[n] with the line as the script reads it: text, characters and comments become spaces or x,
# so that nothing in them reads as code. inside[n] is 1 if the line starts in a multi-line text or comment.
function scan(    n, text, i, c, rest, s, depth, intext) {
	depth = 0
	intext = 0
	for (n = 1; n <= count; n++) {
		text = lines[n]
		inside[n] = (depth > 0 || intext)
		s = ""
		i = 1
		while (i <= length(text)) {
			c = substr(text, i, 1)
			rest = substr(text, i)
			if (intext) {
				if (rest ~ /^"""/) { intext = 0; s = s "\"\"\""; i += 3 }
				else { s = s "x"; i++ }
				continue
			}
			if (depth > 0) {
				if (rest ~ /^\{-/) { depth++; s = s "  "; i += 2 }
				else if (rest ~ /^-\}/) { depth--; s = s "  "; i += 2 }
				else { s = s " "; i++ }
				continue
			}
			if (rest ~ /^\{-/) { depth = 1; s = s "  "; i += 2; continue }
			if (rest ~ /^--/) { s = s blanks(length(rest)); break }
			if (rest ~ /^"""/) { intext = 1; s = s "\"\"\""; i += 3; continue }
			if (c == "\"" && match(rest, /^"([^"\\]|\\.)*"?/)) {
				s = s "\"" xs(RLENGTH - 2) (RLENGTH > 1 ? "\"" : "")
				i += RLENGTH
				continue
			}
			if (c == "?" && match(rest, /^\?(\\.|[^\\])/) && (i == 1 || substr(text, i - 1, 1) !~ /[A-Za-z0-9_'!]/)) {
				s = s xs(RLENGTH)
				i += RLENGTH
				continue
			}
			s = s c
			i++
		}
		code[n] = s
	}
}

function blanks(k,    s) { s = ""; while (k-- > 0) s = s " "; return s }
function xs(k,    s) { s = ""; while (k-- > 0) s = s "x"; return s }

function indent(text) {
	match(text, /^ */)
	return RLENGTH
}

function trim(text) {
	sub(/^[ \t]+/, "", text)
	sub(/[ \t]+$/, "", text)
	return text
}

# A block of statements ("stmt"), of cases ("arms"), or of a top-level value ("value").
# The cases of a block of arms are statements if arms is "stmt".
function push(ind, type, params, line, arms) {
	sp++
	bind[sp] = ind
	btype[sp] = type
	bparams[sp] = params
	bline[sp] = line
	barms[sp] = arms
	bvar[sp] = ""
	bvarLine[sp] = 0
	bsig[sp] = 0
}

# The position of the first `=` or `->` (as given) outside brackets in code[n], or 0.
function token(n, wanted,    text, i, c, depth, width, before, after) {
	text = code[n]
	depth = 0
	width = length(wanted)
	for (i = 1; i <= length(text); i++) {
		c = substr(text, i, 1)
		if (c ~ /[(\[{]/) depth++
		else if (c ~ /[)\]}]/) depth--
		else if (depth == 0 && substr(text, i, width) == wanted) {
			before = i > 1 ? substr(text, i - 1, 1) : " "
			after = substr(text, i + width, 1)
			if (before !~ /[!$%^&*=+<>~\\\/|:.-]/ && after !~ /[!$%^&*=+<>~\\\/|:.-]/) return i
		}
	}
	return 0
}

function lastWord(n,    text) {
	text = trim(code[n])
	if (match(text, /[A-Za-z_][A-Za-z0-9_'!]*$/) && (RSTART == 1 || substr(text, RSTART - 1, 1) !~ /[A-Za-z0-9_'!.]/)) return substr(text, RSTART)
	if (text ~ /[^!$%^&*=+<>~\\\/|:.-]->$/ || text == "->") return "->"
	if (text ~ /[^!$%^&*=+<>~\\\/|:.-]=$/ || text == "=") return "="
	return ""
}

# A line at a block's indentation that carries on the statement above it, such as `else ()`.
function continues(n,    text) {
	text = trim(code[n])
	return text ~ /^(else|then|with)([^A-Za-z0-9_'!]|$)/ || text ~ /^[)\]},|!$%^&*=+<>~\\\/:.-]/ && text !~ /^!/
}

# An `else` with its code on the same line, such as `else if canMove then move` or `else turnLeft`.
# Worlds.at sends the line before it runs the condition or the code.
function branch(n,    text, start, end, at, m) {
	text = code[n]
	sub(/ +$/, "", text)
	end = length(text)
	start = index(text, "else") + 4
	if (substr(text, start) ~ /^ +if /) {
		start += index(substr(text, start), "if") + 2
		at = keyword(n, "then", start)
		if (!at) return
		end = at - 1
		while (substr(text, end, 1) == " ") end--
	} else {
		for (m = n + 1; m <= count; m++) {
			if (inside[m] || code[m] ~ /^[ \t]*$/) continue
			if (indent(code[m]) > bind[sp]) return
			break
		}
	}
	while (substr(text, start, 1) == " ") start++
	if (start > end || substr(text, start, end - start + 1) ~ /^\(\)$/ || !balanced(substr(text, start, end - start + 1))) return
	out[n] = substr(lines[n], 1, start - 1) "Worlds.at " n " (do " substr(lines[n], start, end - start + 1) ")" substr(lines[n], end + 1)
}

function balanced(text,    i, c, depth) {
	depth = 0
	for (i = 1; i <= length(text); i++) {
		c = substr(text, i, 1)
		if (c ~ /[(\[{]/) depth++
		else if (c ~ /[)\]}]/ && --depth < 0) return 0
	}
	return depth == 0
}

# The position of a keyword outside brackets in code[n], from position from, or 0.
function keyword(n, wanted, from,    text, i, c, depth, width) {
	text = code[n]
	depth = 0
	width = length(wanted)
	for (i = from; i <= length(text); i++) {
		c = substr(text, i, 1)
		if (c ~ /[(\[{]/) depth++
		else if (c ~ /[)\]}]/) depth--
		else if (depth == 0 && substr(text, i, width) == wanted && substr(text, i - 1, 1) !~ /[A-Za-z0-9_'!.]/ && substr(text, i + width, 1) !~ /[A-Za-z0-9_'!]/) return i
	}
	return 0
}

# Sets what kind of block the next line opens, from the word that ends this line.
function opener(n,    word, inherit) {
	word = lastWord(n)
	inherit = sp > 0 ? (btype[sp] == "arms" ? barms[sp] : btype[sp]) : "value"
	if (word == "->" && sp > 0 && btype[sp] == "arms" && indent(code[n]) == bind[sp]) open(n, barms[sp], "")
	else if (word == "do" || word == "->") open(n, "stmt", "")
	else if (word == "cases") open(n, "arms", "stmt")
	else if (word == "with") open(n, "arms", inherit)
	else if (word ~ /^(then|else|let|handle|=)$/) open(n, inherit, "")
}

function open(n, type, arms) {
	if (pending != "" && pendingLine == n) return
	pending = type
	pendingArms = arms
	pendingOver = sp > 0 ? bind[sp] : 0
	pendingParams = ""
	pendingLine = n
}

# The words before the `=` of a definition: its name, then its parameters, or "" if it isn't one.
function definition(n, at,    lhs) {
	lhs = trim(substr(code[n], 1, at - 1))
	if (lhs !~ /^[a-z_][A-Za-z0-9_'!.]*( +[a-z_][A-Za-z0-9_'!]*)*$/) return ""
	return lhs
}

function topLevel(n,    at, lhs, words, k, i, params, rest) {
	if (code[n] ~ /^(use|type|unique|structural|ability|test>|>|\{\{)/) return
	at = token(n, "=")
	if (!at) return
	lhs = definition(n, at)
	if (lhs == "") return
	k = split(lhs, words, / +/)
	params = ""
	for (i = 2; i <= k; i++) if (words[i] != "_") params = params " " words[i]
	rest = trim(substr(code[n], at + 1))
	if (k > 1 || rest ~ /^cases( |$)/) body(n, at, 0, params, rest)
	else opener(n)
}

# A definition with parameters: its body is a block of statements.
# A body on the same line moves to lines of its own, one space deeper than the definition.
function body(n, at, ind, params, rest,    deeper, m, text) {
	if (rest == "") {
		open(n, "stmt", "")
		pendingParams = params
		return
	}
	if (rest ~ /^cases( |$)/) {
		opener(n)
		return
	}
	deeper = ind + 1
	for (m = n + 1; m <= count; m++) {
		if (inside[m] || code[m] ~ /^[ \t]*$/) continue
		if (indent(code[m]) <= ind) break
		if (indent(code[m]) <= deeper) { opener(n); return }
	}
	text = substr(lines[n], at + 1)
	sub(/^ +/, "", text)
	out[n] = substr(lines[n], 1, at) "\n" paramVars(blanks(deeper), params, n) blanks(deeper) "_ = Worlds.line " n "\n" blanks(deeper) text
	push(deeper, "stmt", "", n, "")
	opener(n)
}

function paramVars(pad, params, line,    words, k, i, s) {
	s = ""
	k = split(trim(params), words, / +/)
	for (i = 1; i <= k; i++) if (words[i] != "") s = s pad "_ = Worlds.var " line " \"" words[i] "\" " words[i] "\n"
	return s
}

# A statement in a block: the line is sent before it runs, after what the statement above it set.
function statement(n,    text, word, pad, before, at, lhs, words, k, i, names, rest, m) {
	text = trim(code[n])
	pad = blanks(bind[sp])
	before = ""
	if (bvar[sp] != "") before = paramVars(pad, bvar[sp], bvarLine[sp])
	bvar[sp] = ""
	if (bparams[sp] != "") before = before paramVars(pad, bparams[sp], bline[sp])
	bparams[sp] = ""
	if (text ~ /^use /) { out[n] = before out[n]; return }

	at = token(n, "=")
	if (!at && token(n, ":")) {
		# A type signature: the line of the definition under it goes before both.
		for (m = n + 1; m <= count; m++) if (!inside[m] && code[m] !~ /^[ \t]*$/) break
		out[n] = before pad "_ = Worlds.line " (m <= count ? m : n) "\n" out[n]
		bsig[sp] = 1
		return
	}
	if (bsig[sp]) bsig[sp] = 0
	else before = before pad "_ = Worlds.line " n "\n"
	out[n] = before out[n]
	if (!at) return

	rest = trim(substr(code[n], at + 1))
	lhs = definition(n, at)
	if (lhs != "") {
		k = split(lhs, words, / +/)
		if (k > 1) {
			names = ""
			for (i = 2; i <= k; i++) if (words[i] != "_") names = names " " words[i]
			body(n, at, bind[sp], names, rest)
			return
		}
		if (lhs == "_" || rest ~ /^(do|cases)( |$)/ || token(n, "->") > at) return
		bvar[sp] = lhs
		bvarLine[sp] = n
		return
	}
	# A pattern such as (a, b) = pair: each name in it is a variable.
	lhs = substr(code[n], 1, at - 1)
	names = ""
	while (match(lhs, /[A-Za-z_][A-Za-z0-9_'!.]*/)) {
		word = substr(lhs, RSTART, RLENGTH)
		if (word ~ /^[a-z][A-Za-z0-9_'!]*$/) names = names " " word
		lhs = substr(lhs, RSTART + RLENGTH)
	}
	bvar[sp] = names
	bvarLine[sp] = n
}

# One case of a `match` or `cases`. A body on the same line moves to lines of its own.
function arm(n,    at, rest, deeper, m, text) {
	at = token(n, "->")
	if (!at || barms[sp] != "stmt") return
	rest = trim(substr(code[n], at + 2))
	if (rest == "") return
	deeper = bind[sp] + 1
	for (m = n + 1; m <= count; m++) {
		if (inside[m] || code[m] ~ /^[ \t]*$/) continue
		if (indent(code[m]) <= bind[sp]) break
		if (indent(code[m]) <= deeper) return
	}
	text = substr(lines[n], at + 2)
	sub(/^ +/, "", text)
	out[n] = substr(lines[n], 1, at + 1) "\n" blanks(deeper) "_ = Worlds.line " n "\n" blanks(deeper) text
	push(deeper, "stmt", "", n, "")
}
