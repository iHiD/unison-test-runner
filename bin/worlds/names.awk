# Prints the hash and the short name of each constructor in the names tables of a transcript's output, one to a line:
#
#   awk -f names.awk build/build.output.md
#
# A row such as "  #nirp5os0q6#0   Term   lib.unison_base_6_3_1.Optional.Some," prints "#nirp5os0q6#0", a tab and "Some".

/^  #[0-9a-z]+#[0-9]+ +Term +/ {
	name = $3
	sub(/,$/, "", name)
	sub(/.*\./, "", name)
	print $1 "\t" name
}
