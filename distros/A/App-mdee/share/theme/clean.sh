# Clean theme - leave out what is not seen in the document rendered:
# the code of a diagram drawn (a note takes its place), comments and
# front matter, and the line of an image shown
md_config+=(diagram_source=0 image_source=0 omit=comment:front_matter)
