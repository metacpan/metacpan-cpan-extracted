# This project uses the makefile framework that yagg's generated code uses.
# It includes yagg's copy of the framework and its util/ scripts, so yagg
# must be installed, or run "make YAGG_TEMPLATE=/path/to/input_generator_code".

PROJECTNAME = logical_expression_parser
LIBRARY_NAME = logical_expression_parser_library
EXTRA_DIST_FILES = README

YAGG_TEMPLATE ?= $(shell perl -Myagg::Config -e 'print $$yagg::Config{"template_path"}')

ifeq ($(YAGG_TEMPLATE),)
$(error Can't find yagg's input_generator_code. Install yagg or set YAGG_TEMPLATE)
endif

UTILSDIR = $(YAGG_TEMPLATE)/util

include $(YAGG_TEMPLATE)/GNUmakefile
