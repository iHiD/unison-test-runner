# Prints a copy of a Unison file in which each print knows its line:
#
#   awk -f stdout.awk main.u > printed.u
#
# The script rewrites `printLine` on line 7 into `(Worlds.printLine 7)`, and `print` into `(Worlds.print 7)`.
# No line of the code moves.
# It leaves alone a name that the file defines at the top level, a line that starts with `use`, comments and text.

{
	lines[++count] = $0
	if (match($0, /^[a-z_][A-Za-z0-9_'!]*/)) own[substr($0, 1, RLENGTH)] = 1
}

END {
	for (n = 1; n <= count; n++) print rewrite(lines[n], n)
}

function rewrite(text, line,    out, i, c, rest, word, name) {
	if (!in_text && !in_comment && text ~ /^[ \t]*use[ \t]/) return text

	out = ""
	i = 1
	while (i <= length(text)) {
		c = substr(text, i, 1)
		rest = substr(text, i)

		if (in_text) {
			# A multi-line text literal ends at the next three quotes.
			if (rest ~ /^"""/) { in_text = 0; out = out "\"\"\""; i += 3 }
			else { out = out c; i++ }
			continue
		}
		if (in_comment) {
			if (rest ~ /^-\}/) { in_comment = 0; out = out "-}"; i += 2 }
			else { out = out c; i++ }
			continue
		}

		if (rest ~ /^--/) return out rest
		if (rest ~ /^\{-/) { in_comment = 1; out = out "{-"; i += 2; continue }
		if (rest ~ /^"""/) { in_text = 1; out = out "\"\"\""; i += 3; continue }
		if (c == "\"" && match(rest, /^"([^"\\]|\\.)*"?/)) {
			out = out substr(rest, 1, RLENGTH)
			i += RLENGTH
			continue
		}
		# A character literal, such as ?a or ?\n.
		if (c == "?" && match(rest, /^\?(\\.|[^\\])/)) {
			out = out substr(rest, 1, RLENGTH)
			i += RLENGTH
			continue
		}

		if (match(rest, /^[A-Za-z_][A-Za-z0-9_'!]*(\.[A-Za-z_][A-Za-z0-9_'!]*)*/)) {
			word = substr(rest, 1, RLENGTH)
			i += RLENGTH
			name = word
			sub(/^(IO\.)?console\./, "", name)
			if ((name == "printLine" || name == "print") && !(word in own) && out !~ /[.#]$/) {
				out = out "(Worlds." name " " line ")"
			} else {
				out = out word
			}
			continue
		}

		out = out c
		i++
	}
	return out
}
