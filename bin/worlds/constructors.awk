# Prints the full name of each constructor of the types that a Unison file declares, one to a line:
#
#   awk -f constructors.awk main.u
#
# `type Shape = Circle Nat | Square Nat` prints Shape.Circle and Shape.Square.
# A record, such as `type Point = { x : Nat, y : Nat }`, has one constructor, Point.

/^[^ \t]/ { finish() }

/^((unique|structural) +)?type +[A-Z]/ {
	declaration = $0
	next
}

declaration != "" { declaration = declaration " " $0 }

END { finish() }

function finish(    at, name, body, alternatives, k, i, alternative) {
	if (declaration == "") return
	gsub(/--.*/, "", declaration)
	sub(/^((unique|structural) +)?type +/, "", declaration)
	match(declaration, /^[A-Z][A-Za-z0-9_'.]*/)
	name = substr(declaration, 1, RLENGTH)
	at = index(declaration, "=")
	if (name != "" && at > 0) {
		body = substr(declaration, at + 1)
		if (body ~ /^[ \t]*\{/) {
			print name
		} else {
			k = split(body, alternatives, "|")
			for (i = 1; i <= k; i++) {
				alternative = alternatives[i]
				sub(/^[ \t]+/, "", alternative)
				if (match(alternative, /^[A-Z][A-Za-z0-9_']*/)) print name "." substr(alternative, 1, RLENGTH)
			}
		}
	}
	declaration = ""
}
