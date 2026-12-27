# Unison gives a function no way to learn the line it was called from.
# So the test runner's build runs this script and builds what it prints:
#
#   awk -f preprocess.awk <every other .u file> main.u > <a copy of main.u>
#
# Each library's ability has an `atLine` request, and the script rewrites `move` on line 7 of main.u
# into `(let Maze.atLine 7; Maze.move)`. No line of the code moves.

FILENAME !~ /(^|\/)main\.u$/ {
	# An ability's requests are the indented lines under `ability Maze where`, such as "  move : ()".
	if (match($0, /^ability [A-Z][A-Za-z0-9_]* where/)) {
		ability = substr($0, 9, RLENGTH - 14)
	} else if ($0 ~ /^[^ \t]/) {
		ability = ""
	} else if (ability != "" && match($0, /^[ \t]+[a-z][A-Za-z0-9_]* :/)) {
		name = substr($0, 1, RLENGTH - 2)
		gsub(/[ \t]/, "", name)
		if (name == "atLine") traced[ability] = 1
		else request[name] = ability
	}
	next
}

{
	lines[++count] = $0
	# A name that the program defines for itself is the program's own, so only `Maze.move` is the library's then.
	if (match($0, /^[a-z_][A-Za-z0-9_'!]*/)) own[substr($0, 1, RLENGTH)] = 1
}

END {
	for (n = 1; n <= count; n++) print rewrite(lines[n], n)
}

function rewrite(text, line,    out, i, c, rest, word, name, dot, prefix) {
	if (text ~ /^[ \t]*use[ \t]/) return text

	out = ""
	i = 1
	while (i <= length(text)) {
		c = substr(text, i, 1)
		rest = substr(text, i)

		if (in_text) {
			# A multi-line text literal ends at the next three quotes.
			if (rest ~ /^"""/) {
				in_text = 0
				out = out "\"\"\""
				i += 3
			} else {
				out = out c
				i++
			}
			continue
		}

		if (rest ~ /^--/) return out rest

		if (rest ~ /^"""/) {
			in_text = 1
			out = out "\"\"\""
			i += 3
			continue
		}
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
			prefix = ""
			while ((dot = index(name, ".")) > 0) {
				prefix = prefix (prefix == "" ? "" : ".") substr(name, 1, dot - 1)
				name = substr(name, dot + 1)
			}
			if ((name in request) && (request[name] in traced) && (prefix == "" ? !(name in own) : prefix == request[name]) && out !~ /[.#]$/) {
				out = out "(let " request[name] ".atLine " line "; " request[name] "." name ")"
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
