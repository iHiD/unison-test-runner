# Prints UCM's error for a program that doesn't build as one @error_raised event:
#
#   awk -f compile-error.awk error.txt coloured.txt
#
# error.txt is the error as a transcript prints it. It shows the code with its line numbers, as in "    4 |   moev".
# coloured.txt is what an interactive UCM prints for the same `load`. It colours the code that the error is about,
# in bright red, which gives the columns.
#
# The kind is "syntax" if UCM's parser reported the error, from the words it starts with, and "compile" for the rest.

FNR == 1 { file++ }

file == 1 {
	raw = raw (raw == "" ? "" : "\n") $0
	if (match($0, /^ +[0-9]+ \| /)) {
		if (!line) {
			# The words above the first line of code say what the error is.
			heading = paragraph
			for (i = count; i >= 1; i--) heading = paragraphs[i] " " heading
			gsub(/  +/, " ", heading)
			number = $0
			sub(/^ +/, "", number)
			sub(/ .*/, "", number)
			line = number
		}
		seen = 1
		next
	}
	if (seen && firstAfter == "" && $0 !~ /^ *$/) {
		firstAfter = $0
		sub(/^ +/, "", firstAfter)
	}
	text = $0
	gsub(/^ +| +$/, "", text)
	if (text == "") {
		if (paragraph != "") paragraphs[++count] = paragraph
		paragraph = ""
		if (seen) after = 1
		next
	}
	if (!seen || after) paragraph = paragraph (paragraph == "" ? "" : " ") text
	next
}

# The first line of code with bright red in it, such as "    4 |   ESC[0mESC[91mmoevESC[0m".
file == 2 && !start && /^ +[0-9]+ \| / && index($0, "\033[91m") {
	number = $0
	sub(/^ +/, "", number)
	sub(/ .*/, "", number)
	if (number != line) next
	code = substr($0, index($0, "| ") + 2)
	column = 0
	red = 0
	while (code != "") {
		if (match(code, /^\033\[[0-9;]*m/)) {
			red = substr(code, 1, RLENGTH) == "\033[91m"
			code = substr(code, RLENGTH + 1)
			continue
		}
		column++
		if (red) {
			if (!start) start = column
			end = column + 1
		}
		code = substr(code, 2)
	}
}

END {
	if (paragraph != "") paragraphs[++count] = paragraph
	message = heading
	if (message ~ /^I got confused here:? *$/ && firstAfter != "") message = firstAfter
	sub(/:? *$/, "", message)
	kind = paragraphs[1] ~ syntax() ? "syntax" : "compile"
	printf "@error_raised\t%s\t%s\t\t%s", kind, line, escape(message)
	if (start) printf "\tstart_column\t%d\tend_column\t%d", start, end
	printf "\traw\t%s\n", escape(raw)
}

# The words that start the errors of UCM's parser, from renderParseErrors in UCM's PrintError.hs.
function syntax() {
	return "^(I got confused here|I found a |I found an indentation error|The identifier .* reserved|The infix identifier|This bytes literal|This number isn't valid syntax|Invalid hash|I couldn't parse this|This text is missing a closing quote|This isn't a valid escape character|The parser |I was expecting something after|I was expecting an indented block|This looks like the start of an expression|You provided a type signature, but I didn't find|I expected a block after this|I expected a non-empty watch expression|I expected to see `structural` or `unique`|The last element of a block must be an expression|Not all the branches of this pattern matching|Floating point pattern matching is disallowed|The first argument of a `use` statement|I don't currently support creating definitions)"
}

function escape(text,    out, i, c) {
	out = ""
	for (i = 1; i <= length(text); i++) {
		c = substr(text, i, 1)
		if (c == "\\") out = out "\\\\"
		else if (c == "\t") out = out "\\t"
		else if (c == "\n") out = out "\\n"
		else if (c == "\r") out = out "\\r"
		else out = out c
	}
	return out
}
