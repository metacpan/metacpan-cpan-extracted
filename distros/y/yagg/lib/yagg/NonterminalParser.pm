####################################################################
#
#    This file was generated using Parse::Yapp version 1.21.
#
#        Don't edit this file, use source file instead.
#
#             ANY CHANGE MADE HERE WILL BE LOST !
#
####################################################################
package yagg::NonterminalParser;
use vars qw ( @ISA );
use strict;

@ISA= qw ( Parse::Yapp::Driver );
use Parse::Yapp::Driver;

#line 1 "etc/nonterminal_parser_grammar.yp"

# (c) Copyright David Coppit 2004, all rights reserved. (See COPYRIGHT in the yagg documentation for use and
# distribution rights.)
#
# Written by David Coppit <david@coppit.org>
#
# This grammar is based on that of Bison 3.8 (src/parse-gram.y), and before that Bison 1.05. I've left out undocumented
# features, and definitions that are unused. A version of this file was submitted to Francois Desarmenien, the author of
# Parse::Yapp. Hopefully he will decide to use it to update his grammar parser.
#line 12 "etc/nonterminal_parser_grammar.yp"

use Carp;

my ($input, $lexlevel, @lineno, $nberr, $prec, $precedences, $labelno);
my ($syms, $declarations, $epilogue, $token, $term, $nterm, $rules, $precterm, $start, $nullable, $aliases);
my $terminal_values;
my ($expect, $first_lhs, $types, $union, $value_type, $ignored, $other_starts);

# Bison's identifiers, which can have dots and dashes
my $id_re = qr/[A-Za-z_.][-A-Za-z0-9_.]*/;

# Bison's directives, by the token yagg's parser uses for each. Like bison, _ and - are the same in them.
my %directives = (
  (map { $_ => 'PERCENT_OPTION' }
      qw(debug locations glr-parser nondeterministic-parser no-lines pure-parser token-table verbose yacc error-verbose
      fixed-output-files)),
  (map { $_ => 'PERCENT_OPTION_STRING' } qw(language require skeleton file-prefix name-prefix output)),
  (map { $_ => 'PERCENT_OPTION_STRING_OPT' } qw(header defines)),
  (map { $_ => 'PERCENT_GRAMMAR_OPTION' } qw(default-prec no-default-prec)),
  (map { $_ => 'PERCENT_PARAM' } qw(param parse-param lex-param)),
  'binary' => 'PERCENT_NONASSOC',
  'code' => 'PERCENT_CODE',
  'define' => 'PERCENT_DEFINE',
  'destructor' => 'PERCENT_DESTRUCTOR',
  'dprec' => 'PERCENT_DPREC',
  'empty' => 'PERCENT_EMPTY',
  'expect' => 'PERCENT_EXPECT',
  'expect-rr' => 'PERCENT_EXPECT_RR',
  'initial-action' => 'PERCENT_INITIAL_ACTION',
  'left' => 'PERCENT_LEFT',
  'merge' => 'PERCENT_MERGE',
  'nonassoc' => 'PERCENT_NONASSOC',
  'nterm' => 'PERCENT_NTERM',
  'prec' => 'PERCENT_PREC',
  'precedence' => 'PERCENT_PRECEDENCE',
  'printer' => 'PERCENT_PRINTER',
  'right' => 'PERCENT_RIGHT',
  'start' => 'PERCENT_START',
  'term' => 'PERCENT_TOKEN',
  'token' => 'PERCENT_TOKEN',
  'type' => 'PERCENT_TYPE',
  'union' => 'PERCENT_UNION',
);


sub new {
        my($class)=shift;
        ref($class)
    and $class=ref($class);

    my($self)=$class->SUPER::new( yyversion => '1.21',
                                  yystates =>
[
	{#State 0
		DEFAULT => -3,
		GOTOS => {
			'input' => 2,
			'prologue_declarations' => 1
		}
	},
	{#State 1
		ACTIONS => {
			"%%" => 7,
			'PERCENT_INITIAL_ACTION' => 6,
			'PERCENT_EXPECT_RR' => 5,
			'PERCENT_OPTION_STRING_OPT' => 3,
			'PERCENT_DEFINE' => 12,
			'PERCENT_NTERM' => 13,
			'PERCENT_START' => 9,
			'PERCENT_OPTION_STRING' => 10,
			'PERCENT_OPTION' => 11,
			'PERCENT_PRECEDENCE' => 8,
			'PROLOGUE' => 22,
			'PERCENT_PARAM' => 21,
			'PERCENT_UNION' => 20,
			'PERCENT_RIGHT' => 19,
			'PERCENT_PRINTER' => 17,
			'PERCENT_DESTRUCTOR' => 15,
			'PERCENT_GRAMMAR_OPTION' => 14,
			'PERCENT_TOKEN' => 29,
			'PERCENT_EXPECT' => 30,
			'PERCENT_LEFT' => 28,
			'PERCENT_CODE' => 26,
			'PERCENT_TYPE' => 25,
			'PERCENT_NONASSOC' => 23,
			'SEMICOLON' => 24
		},
		GOTOS => {
			'prologue_declaration' => 16,
			'code_props_type' => 4,
			'grammar_declaration' => 18,
			'symbol_declaration' => 27,
			'precedence_declarator' => 31
		}
	},
	{#State 2
		ACTIONS => {
			'' => 32
		}
	},
	{#State 3
		ACTIONS => {
			'STRING' => 33
		},
		DEFAULT => -83,
		GOTOS => {
			'string_content' => 34,
			'string_content_opt' => 35
		}
	},
	{#State 4
		ACTIONS => {
			'BRACED_CODE' => 36
		}
	},
	{#State 5
		ACTIONS => {
			'INT' => 37
		}
	},
	{#State 6
		ACTIONS => {
			'BRACED_CODE' => 38
		}
	},
	{#State 7
		ACTIONS => {
			'PERCENT_UNION' => 20,
			'PERCENT_DESTRUCTOR' => 15,
			'PERCENT_GRAMMAR_OPTION' => 14,
			'PERCENT_RIGHT' => 19,
			'PERCENT_PRINTER' => 17,
			'PERCENT_START' => 9,
			'ID_COLON' => 41,
			'ERROR' => 43,
			'PERCENT_TOKEN' => 29,
			'PERCENT_NTERM' => 13,
			'PERCENT_PRECEDENCE' => 8,
			'PERCENT_TYPE' => 25,
			'PERCENT_NONASSOC' => 23,
			'PERCENT_LEFT' => 28,
			'PERCENT_CODE' => 26
		},
		DEFAULT => -2,
		GOTOS => {
			'precedence_declarator' => 31,
			'rules' => 40,
			'rules_or_grammar_declaration' => 42,
			'grammar_declaration' => 39,
			'symbol_declaration' => 27,
			'code_props_type' => 4,
			'grammar' => 44
		}
	},
	{#State 8
		DEFAULT => -36
	},
	{#State 9
		ACTIONS => {
			'IDENT' => 48,
			'STRING' => 46,
			'CHAR' => 52
		},
		GOTOS => {
			'ID' => 49,
			'symbols_1' => 45,
			'char_as_id' => 47,
			'symbol' => 51,
			'string_as_id' => 50
		}
	},
	{#State 10
		ACTIONS => {
			'EQUAL' => 53
		},
		DEFAULT => -81,
		GOTOS => {
			'equal_opt' => 54
		}
	},
	{#State 11
		DEFAULT => -7
	},
	{#State 12
		ACTIONS => {
			'IDENT' => 56
		},
		GOTOS => {
			'variable' => 55
		}
	},
	{#State 13
		ACTIONS => {
			'IDENT' => 48,
			'CHAR' => 52,
			'TYPE' => 59
		},
		GOTOS => {
			'char_as_id' => 63,
			'token_decl_1' => 57,
			'token_decl' => 62,
			'ID' => 58,
			'id' => 61,
			'token_decls' => 60
		}
	},
	{#State 14
		DEFAULT => -21
	},
	{#State 15
		DEFAULT => -25
	},
	{#State 16
		DEFAULT => -4
	},
	{#State 17
		DEFAULT => -26
	},
	{#State 18
		DEFAULT => -5
	},
	{#State 19
		DEFAULT => -34
	},
	{#State 20
		ACTIONS => {
			'IDENT' => 65
		},
		DEFAULT => -27,
		GOTOS => {
			'union_name' => 64
		}
	},
	{#State 21
		DEFAULT => -16,
		GOTOS => {
			'params_opt' => 66
		}
	},
	{#State 22
		DEFAULT => -6
	},
	{#State 23
		DEFAULT => -35
	},
	{#State 24
		DEFAULT => -15
	},
	{#State 25
		ACTIONS => {
			'IDENT' => 48,
			'TYPE' => 69,
			'CHAR' => 52,
			'STRING' => 46
		},
		GOTOS => {
			'symbols_1' => 68,
			'ID' => 49,
			'symbol_decls' => 67,
			'symbol' => 51,
			'string_as_id' => 50,
			'char_as_id' => 47
		}
	},
	{#State 26
		ACTIONS => {
			'BRACED_CODE' => 71,
			'IDENT' => 70
		}
	},
	{#State 27
		DEFAULT => -18
	},
	{#State 28
		DEFAULT => -33
	},
	{#State 29
		ACTIONS => {
			'TYPE' => 59,
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'token_decl_1' => 57,
			'char_as_id' => 63,
			'token_decl' => 62,
			'ID' => 58,
			'token_decls' => 72,
			'id' => 61
		}
	},
	{#State 30
		ACTIONS => {
			'INT' => 73
		}
	},
	{#State 31
		ACTIONS => {
			'STRING' => 78,
			'CHAR' => 52,
			'TYPE' => 76,
			'IDENT' => 48
		},
		GOTOS => {
			'ID' => 58,
			'token_decls_for_prec' => 79,
			'char_as_id' => 63,
			'id' => 77,
			'token_decl_for_prec' => 74,
			'token_decl_for_prec_1' => 75
		}
	},
	{#State 32
		DEFAULT => 0
	},
	{#State 33
		DEFAULT => -116
	},
	{#State 34
		DEFAULT => -84
	},
	{#State 35
		DEFAULT => -9
	},
	{#State 36
		ACTIONS => {
			'TAG_ANY' => 83,
			'IDENT' => 48,
			'STRING' => 46,
			'TAG_NONE' => 80,
			'CHAR' => 52,
			'TYPE' => 85
		},
		GOTOS => {
			'char_as_id' => 47,
			'string_as_id' => 50,
			'generic_symlist_item' => 81,
			'symbol' => 82,
			'tag' => 86,
			'ID' => 49,
			'generic_symlist' => 84
		}
	},
	{#State 37
		DEFAULT => -12
	},
	{#State 38
		DEFAULT => -13
	},
	{#State 39
		ACTIONS => {
			'SEMICOLON' => 87
		}
	},
	{#State 40
		DEFAULT => -87
	},
	{#State 41
		DEFAULT => -95,
		GOTOS => {
			'rhses_1' => 88,
			'rhs' => 89
		}
	},
	{#State 42
		DEFAULT => -85
	},
	{#State 43
		ACTIONS => {
			'SEMICOLON' => 90,
			'IDENT' => 48,
			'CHAR' => 52,
			'STRING' => 46
		},
		GOTOS => {
			'symbol' => 91,
			'string_as_id' => 50,
			'char_as_id' => 47,
			'ID' => 49
		}
	},
	{#State 44
		ACTIONS => {
			'PERCENT_START' => 9,
			'PERCENT_TOKEN' => 29,
			'PERCENT_NTERM' => 13,
			'ERROR' => 43,
			'ID_COLON' => 41,
			'PERCENT_NONASSOC' => 23,
			'PERCENT_TYPE' => 25,
			'PERCENT_PRECEDENCE' => 8,
			'PERCENT_CODE' => 26,
			'PERCENT_LEFT' => 28,
			'PERCENT_UNION' => 20,
			"%%" => 93,
			'PERCENT_GRAMMAR_OPTION' => 14,
			'PERCENT_DESTRUCTOR' => 15,
			'PERCENT_PRINTER' => 17,
			'PERCENT_RIGHT' => 19
		},
		DEFAULT => -122,
		GOTOS => {
			'code_props_type' => 4,
			'rules_or_grammar_declaration' => 94,
			'rules' => 40,
			'precedence_declarator' => 31,
			'grammar_declaration' => 39,
			'epilogue_opt' => 92,
			'symbol_declaration' => 27
		}
	},
	{#State 45
		ACTIONS => {
			'IDENT' => 48,
			'STRING' => 46,
			'CHAR' => 52
		},
		DEFAULT => -19,
		GOTOS => {
			'ID' => 49,
			'symbol' => 95,
			'string_as_id' => 50,
			'char_as_id' => 47
		}
	},
	{#State 46
		DEFAULT => -112
	},
	{#State 47
		DEFAULT => -113
	},
	{#State 48
		DEFAULT => -124
	},
	{#State 49
		DEFAULT => -109
	},
	{#State 50
		DEFAULT => -110
	},
	{#State 51
		DEFAULT => -79
	},
	{#State 52
		DEFAULT => -114
	},
	{#State 53
		DEFAULT => -82
	},
	{#State 54
		ACTIONS => {
			'STRING' => 33
		},
		GOTOS => {
			'string_content' => 96
		}
	},
	{#State 55
		ACTIONS => {
			'BRACED_CODE' => 100,
			'STRING' => 99,
			'IDENT' => 97
		},
		DEFAULT => -118,
		GOTOS => {
			'value' => 98
		}
	},
	{#State 56
		DEFAULT => -117
	},
	{#State 57
		ACTIONS => {
			'IDENT' => 48,
			'CHAR' => 52
		},
		DEFAULT => -44,
		GOTOS => {
			'char_as_id' => 63,
			'ID' => 58,
			'id' => 61,
			'token_decl' => 101
		}
	},
	{#State 58
		DEFAULT => -62
	},
	{#State 59
		ACTIONS => {
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'char_as_id' => 63,
			'token_decl_1' => 102,
			'id' => 61,
			'token_decl' => 62,
			'ID' => 58
		}
	},
	{#State 60
		ACTIONS => {
			'TYPE' => 103
		},
		DEFAULT => -29
	},
	{#State 61
		ACTIONS => {
			'INT' => 104
		},
		DEFAULT => -64,
		GOTOS => {
			'int_opt' => 105
		}
	},
	{#State 62
		DEFAULT => -47
	},
	{#State 63
		DEFAULT => -63
	},
	{#State 64
		ACTIONS => {
			'BRACED_CODE' => 106
		}
	},
	{#State 65
		DEFAULT => -28
	},
	{#State 66
		ACTIONS => {
			'BRACED_CODE' => 107
		},
		DEFAULT => -14
	},
	{#State 67
		ACTIONS => {
			'TYPE' => 108
		},
		DEFAULT => -31
	},
	{#State 68
		ACTIONS => {
			'STRING' => 46,
			'IDENT' => 48,
			'CHAR' => 52
		},
		DEFAULT => -76,
		GOTOS => {
			'string_as_id' => 50,
			'symbol' => 95,
			'char_as_id' => 47,
			'ID' => 49
		}
	},
	{#State 69
		ACTIONS => {
			'STRING' => 46,
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'ID' => 49,
			'symbols_1' => 109,
			'char_as_id' => 47,
			'string_as_id' => 50,
			'symbol' => 51
		}
	},
	{#State 70
		ACTIONS => {
			'BRACED_CODE' => 110
		}
	},
	{#State 71
		DEFAULT => -22
	},
	{#State 72
		ACTIONS => {
			'TYPE' => 103
		},
		DEFAULT => -30
	},
	{#State 73
		DEFAULT => -11
	},
	{#State 74
		DEFAULT => -72
	},
	{#State 75
		ACTIONS => {
			'IDENT' => 48,
			'STRING' => 78,
			'CHAR' => 52
		},
		DEFAULT => -69,
		GOTOS => {
			'char_as_id' => 63,
			'id' => 77,
			'ID' => 58,
			'token_decl_for_prec' => 111
		}
	},
	{#State 76
		ACTIONS => {
			'CHAR' => 52,
			'STRING' => 78,
			'IDENT' => 48
		},
		GOTOS => {
			'token_decl_for_prec_1' => 112,
			'char_as_id' => 63,
			'token_decl_for_prec' => 74,
			'ID' => 58,
			'id' => 77
		}
	},
	{#State 77
		ACTIONS => {
			'INT' => 104
		},
		DEFAULT => -64,
		GOTOS => {
			'int_opt' => 113
		}
	},
	{#State 78
		DEFAULT => -75
	},
	{#State 79
		ACTIONS => {
			'TYPE' => 114
		},
		DEFAULT => -32
	},
	{#State 80
		DEFAULT => -43
	},
	{#State 81
		DEFAULT => -37
	},
	{#State 82
		DEFAULT => -39
	},
	{#State 83
		DEFAULT => -42
	},
	{#State 84
		ACTIONS => {
			'CHAR' => 52,
			'TAG_NONE' => 80,
			'STRING' => 46,
			'IDENT' => 48,
			'TAG_ANY' => 83,
			'TYPE' => 85
		},
		DEFAULT => -20,
		GOTOS => {
			'tag' => 86,
			'ID' => 49,
			'symbol' => 82,
			'string_as_id' => 50,
			'generic_symlist_item' => 115,
			'char_as_id' => 47
		}
	},
	{#State 85
		DEFAULT => -41
	},
	{#State 86
		DEFAULT => -40
	},
	{#State 87
		DEFAULT => -88
	},
	{#State 88
		ACTIONS => {
			'SEMICOLON' => 116,
			'PIPE' => 117
		},
		DEFAULT => -91
	},
	{#State 89
		ACTIONS => {
			'CHAR' => 52,
			'PERCENT_DPREC' => 124,
			'PERCENT_MERGE' => 122,
			'PREDICATE' => 127,
			'PERCENT_EXPECT_RR' => 125,
			'BRACED_CODE' => -107,
			'PERCENT_EXPECT' => 118,
			'STRING' => 46,
			'TYPE' => 121,
			'IDENT' => 48,
			'PERCENT_EMPTY' => 119,
			'PERCENT_PREC' => 120
		},
		DEFAULT => -92,
		GOTOS => {
			'ID' => 49,
			'char_as_id' => 47,
			'type_opt' => 126,
			'string_as_id' => 50,
			'symbol' => 123
		}
	},
	{#State 90
		DEFAULT => -90
	},
	{#State 91
		ACTIONS => {
			'SEMICOLON' => 128
		}
	},
	{#State 92
		DEFAULT => -1
	},
	{#State 93
		ACTIONS => {
			'EPILOGUE' => 129
		}
	},
	{#State 94
		DEFAULT => -86
	},
	{#State 95
		DEFAULT => -80
	},
	{#State 96
		DEFAULT => -8
	},
	{#State 97
		DEFAULT => -119
	},
	{#State 98
		DEFAULT => -10
	},
	{#State 99
		DEFAULT => -120
	},
	{#State 100
		DEFAULT => -121
	},
	{#State 101
		DEFAULT => -48
	},
	{#State 102
		ACTIONS => {
			'IDENT' => 48,
			'CHAR' => 52
		},
		DEFAULT => -45,
		GOTOS => {
			'token_decl' => 101,
			'id' => 61,
			'ID' => 58,
			'char_as_id' => 63
		}
	},
	{#State 103
		ACTIONS => {
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'id' => 61,
			'ID' => 58,
			'token_decl' => 62,
			'char_as_id' => 63,
			'token_decl_1' => 130
		}
	},
	{#State 104
		DEFAULT => -65
	},
	{#State 105
		ACTIONS => {
			'TSTRING' => 136,
			"(" => 137,
			'STRING' => 133,
			'BRACKETED_ID' => 132,
			"[" => 131
		},
		DEFAULT => -66,
		GOTOS => {
			'string_alias' => 134,
			'terminal_values' => 138,
			'alias' => 135
		}
	},
	{#State 106
		DEFAULT => -24
	},
	{#State 107
		DEFAULT => -17
	},
	{#State 108
		ACTIONS => {
			'STRING' => 46,
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'ID' => 49,
			'symbols_1' => 139,
			'char_as_id' => 47,
			'string_as_id' => 50,
			'symbol' => 51
		}
	},
	{#State 109
		ACTIONS => {
			'STRING' => 46,
			'IDENT' => 48,
			'CHAR' => 52
		},
		DEFAULT => -77,
		GOTOS => {
			'char_as_id' => 47,
			'string_as_id' => 50,
			'symbol' => 95,
			'ID' => 49
		}
	},
	{#State 110
		DEFAULT => -23
	},
	{#State 111
		DEFAULT => -73
	},
	{#State 112
		ACTIONS => {
			'CHAR' => 52,
			'IDENT' => 48,
			'STRING' => 78
		},
		DEFAULT => -70,
		GOTOS => {
			'char_as_id' => 63,
			'token_decl_for_prec' => 111,
			'id' => 77,
			'ID' => 58
		}
	},
	{#State 113
		DEFAULT => -74
	},
	{#State 114
		ACTIONS => {
			'STRING' => 78,
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'ID' => 58,
			'id' => 77,
			'token_decl_for_prec' => 74,
			'token_decl_for_prec_1' => 140,
			'char_as_id' => 63
		}
	},
	{#State 115
		DEFAULT => -38
	},
	{#State 116
		DEFAULT => -94
	},
	{#State 117
		DEFAULT => -95,
		GOTOS => {
			'rhs' => 141
		}
	},
	{#State 118
		ACTIONS => {
			'INT' => 142
		}
	},
	{#State 119
		DEFAULT => -99
	},
	{#State 120
		ACTIONS => {
			'STRING' => 46,
			'CHAR' => 52,
			'IDENT' => 48
		},
		GOTOS => {
			'ID' => 49,
			'char_as_id' => 47,
			'string_as_id' => 50,
			'symbol' => 143
		}
	},
	{#State 121
		DEFAULT => -108
	},
	{#State 122
		ACTIONS => {
			'TYPE' => 144
		}
	},
	{#State 123
		ACTIONS => {
			'BRACKETED_ID' => 145
		},
		DEFAULT => -105,
		GOTOS => {
			'named_ref_opt' => 146
		}
	},
	{#State 124
		ACTIONS => {
			'INT' => 147
		}
	},
	{#State 125
		ACTIONS => {
			'INT' => 148
		}
	},
	{#State 126
		ACTIONS => {
			'BRACED_CODE' => 149
		},
		GOTOS => {
			'action' => 150
		}
	},
	{#State 127
		DEFAULT => -98
	},
	{#State 128
		DEFAULT => -89
	},
	{#State 129
		DEFAULT => -123
	},
	{#State 130
		ACTIONS => {
			'CHAR' => 52,
			'IDENT' => 48
		},
		DEFAULT => -46,
		GOTOS => {
			'token_decl' => 101,
			'ID' => 58,
			'id' => 61,
			'char_as_id' => 63
		}
	},
	{#State 131
		ACTIONS => {
			'IDENT' => 154,
			'INT' => 152,
			'CHAR' => 153,
			'STRING' => 156
		},
		GOTOS => {
			'terminal_value_list' => 155,
			'terminal_value' => 151
		}
	},
	{#State 132
		DEFAULT => -53
	},
	{#State 133
		DEFAULT => -115
	},
	{#State 134
		DEFAULT => -67
	},
	{#State 135
		DEFAULT => -49
	},
	{#State 136
		DEFAULT => -68
	},
	{#State 137
		ACTIONS => {
			'INT' => 152,
			'CHAR' => 153,
			'STRING' => 156,
			'IDENT' => 158
		},
		GOTOS => {
			'terminal_value_list' => 157,
			'terminal_value' => 151
		}
	},
	{#State 138
		DEFAULT => -50
	},
	{#State 139
		ACTIONS => {
			'CHAR' => 52,
			'STRING' => 46,
			'IDENT' => 48
		},
		DEFAULT => -78,
		GOTOS => {
			'symbol' => 95,
			'string_as_id' => 50,
			'char_as_id' => 47,
			'ID' => 49
		}
	},
	{#State 140
		ACTIONS => {
			'STRING' => 78,
			'IDENT' => 48,
			'CHAR' => 52
		},
		DEFAULT => -71,
		GOTOS => {
			'id' => 77,
			'ID' => 58,
			'token_decl_for_prec' => 111,
			'char_as_id' => 63
		}
	},
	{#State 141
		ACTIONS => {
			'PERCENT_DPREC' => 124,
			'CHAR' => 52,
			'PERCENT_MERGE' => 122,
			'PREDICATE' => 127,
			'PERCENT_EXPECT_RR' => 125,
			'BRACED_CODE' => -107,
			'PERCENT_EXPECT' => 118,
			'STRING' => 46,
			'IDENT' => 48,
			'TYPE' => 121,
			'PERCENT_EMPTY' => 119,
			'PERCENT_PREC' => 120
		},
		DEFAULT => -93,
		GOTOS => {
			'ID' => 49,
			'char_as_id' => 47,
			'symbol' => 123,
			'string_as_id' => 50,
			'type_opt' => 126
		}
	},
	{#State 142
		DEFAULT => -103
	},
	{#State 143
		DEFAULT => -100
	},
	{#State 144
		DEFAULT => -102
	},
	{#State 145
		DEFAULT => -106
	},
	{#State 146
		DEFAULT => -96
	},
	{#State 147
		DEFAULT => -101
	},
	{#State 148
		DEFAULT => -104
	},
	{#State 149
		DEFAULT => -111
	},
	{#State 150
		ACTIONS => {
			'BRACKETED_ID' => 145
		},
		DEFAULT => -105,
		GOTOS => {
			'named_ref_opt' => 159
		}
	},
	{#State 151
		DEFAULT => -56
	},
	{#State 152
		DEFAULT => -60
	},
	{#State 153
		DEFAULT => -59
	},
	{#State 154
		ACTIONS => {
			'IDENT' => 160
		},
		DEFAULT => -61
	},
	{#State 155
		ACTIONS => {
			"]" => 161,
			'PIPE' => 162
		}
	},
	{#State 156
		DEFAULT => -58
	},
	{#State 157
		ACTIONS => {
			'PIPE' => 162,
			")" => 163
		}
	},
	{#State 158
		ACTIONS => {
			'IDENT' => 164
		},
		DEFAULT => -61
	},
	{#State 159
		DEFAULT => -97
	},
	{#State 160
		ACTIONS => {
			"]" => 165
		}
	},
	{#State 161
		DEFAULT => -52
	},
	{#State 162
		ACTIONS => {
			'IDENT' => 166,
			'STRING' => 156,
			'INT' => 152,
			'CHAR' => 153
		},
		GOTOS => {
			'terminal_value' => 167
		}
	},
	{#State 163
		DEFAULT => -51
	},
	{#State 164
		ACTIONS => {
			")" => 168
		}
	},
	{#State 165
		DEFAULT => -55
	},
	{#State 166
		DEFAULT => -61
	},
	{#State 167
		DEFAULT => -57
	},
	{#State 168
		DEFAULT => -54
	}
],
                                  yyrules  =>
[
	[#Rule 0
		 '$start', 2, undef
	],
	[#Rule 1
		 'input', 4,
sub
#line 85 "etc/nonterminal_parser_grammar.yp"
{
                # As in bison, the default start symbol is the first rule's left-hand side, not a mid-rule action's
                # nonterminal
                    $start
                or  $start=$first_lhs;

                    ref($$nterm{$start})
                or  _SyntaxError(2,"Start symbol $start not found ".
                                   "in rules section",$_[4][1]);

                for my $other (@$other_starts) {
                        ref($$nterm{$other})
                    or  _SyntaxError(2,"Start symbol $other not found ".
                                       "in rules section",$_[4][1]);
                }

                $$rules[0]=[ '$start', [ $start, chr(0) ], undef, undef ];
            }
	],
	[#Rule 2
		 'input', 2,
sub
#line 104 "etc/nonterminal_parser_grammar.yp"
{ _SyntaxError(2,"No rules in input grammar",$_[2][1]); }
	],
	[#Rule 3
		 'prologue_declarations', 0, undef
	],
	[#Rule 4
		 'prologue_declarations', 2, undef
	],
	[#Rule 5
		 'prologue_declaration', 1, undef
	],
	[#Rule 6
		 'prologue_declaration', 1,
sub
#line 119 "etc/nonterminal_parser_grammar.yp"
{ push(@$declarations,$_[1]); undef }
	],
	[#Rule 7
		 'prologue_declaration', 1,
sub
#line 121 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 8
		 'prologue_declaration', 3,
sub
#line 123 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 9
		 'prologue_declaration', 2,
sub
#line 125 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 10
		 'prologue_declaration', 3,
sub
#line 126 "etc/nonterminal_parser_grammar.yp"
{ _Define($_[2],$_[3]) }
	],
	[#Rule 11
		 'prologue_declaration', 2,
sub
#line 127 "etc/nonterminal_parser_grammar.yp"
{ $expect=$_[2][0]; undef }
	],
	[#Rule 12
		 'prologue_declaration', 2,
sub
#line 128 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 13
		 'prologue_declaration', 2,
sub
#line 130 "etc/nonterminal_parser_grammar.yp"
{
      _SyntaxError(0,"\%initial-action is not supported. Its code will not ".
                     "be run",$_[1][1]);
      undef
    }
	],
	[#Rule 14
		 'prologue_declaration', 2,
sub
#line 135 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 15
		 'prologue_declaration', 1, undef
	],
	[#Rule 16
		 'params_opt', 0, undef
	],
	[#Rule 17
		 'params_opt', 2, undef
	],
	[#Rule 18
		 'grammar_declaration', 1, undef
	],
	[#Rule 19
		 'grammar_declaration', 2,
sub
#line 149 "etc/nonterminal_parser_grammar.yp"
{
      # Literals are skipped: a token can't be the start
      for my $symbol (grep { $$_[0] !~ /^['"]/ } @{$_[2]}) {
        if (!length($start)) {
          $start = $$symbol[0];
        }
        elsif ($$symbol[0] ne $start
               && !grep { $_ eq $$symbol[0] } @$other_starts) {
          push @$other_starts, $$symbol[0];
        }
      }
      undef
    }
	],
	[#Rule 20
		 'grammar_declaration', 3,
sub
#line 163 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 21
		 'grammar_declaration', 1,
sub
#line 164 "etc/nonterminal_parser_grammar.yp"
{ _Ignored($_[1]) }
	],
	[#Rule 22
		 'grammar_declaration', 2,
sub
#line 165 "etc/nonterminal_parser_grammar.yp"
{ _Code(undef,$_[2]) }
	],
	[#Rule 23
		 'grammar_declaration', 3,
sub
#line 166 "etc/nonterminal_parser_grammar.yp"
{ _Code($_[2],$_[3]) }
	],
	[#Rule 24
		 'grammar_declaration', 3,
sub
#line 169 "etc/nonterminal_parser_grammar.yp"
{
      $union = defined($union) ? "$union\n$_[3][0]" : $_[3][0];
      undef
    }
	],
	[#Rule 25
		 'code_props_type', 1, undef
	],
	[#Rule 26
		 'code_props_type', 1, undef
	],
	[#Rule 27
		 'union_name', 0, undef
	],
	[#Rule 28
		 'union_name', 1, undef
	],
	[#Rule 29
		 'symbol_declaration', 2,
sub
#line 187 "etc/nonterminal_parser_grammar.yp"
{
                _SetType(@$_[0,2]) for @{$_[2]};
                undef
            }
	],
	[#Rule 30
		 'symbol_declaration', 2,
sub
#line 192 "etc/nonterminal_parser_grammar.yp"
{
                for (@{$_[2]}) {
                    my ($symbol, $lineno, $type) = @$_;

                    _SetType($symbol, $type);

                        exists($$token{$symbol})
                    and do {
                        # As in bison, a precedence declaration can come first
                        _SyntaxError(0,
                                "Token $symbol redefined: ".
                                "Previously defined line $$token{$symbol}",
                                $lineno)
                          unless defined($$precedences{$symbol});
                        next;
                    };
                    $$token{$symbol}=$lineno;
                    $$term{$symbol} = [ ];
                }
                undef
            }
	],
	[#Rule 31
		 'symbol_declaration', 2,
sub
#line 216 "etc/nonterminal_parser_grammar.yp"
{
                _SetType(@$_[0,2]) for @{$_[2]};
                undef
            }
	],
	[#Rule 32
		 'symbol_declaration', 2,
sub
#line 221 "etc/nonterminal_parser_grammar.yp"
{
      for (@{$_[2]}) {
          my ($symbol, $lineno, $type) = @$_;

          _SetType($symbol, $type);

              defined($$precedences{$symbol})
          and do {
              _SyntaxError(1,
                  "Precedence for symbol $symbol redefined: ".
                  "Previously defined line $$precedences{$symbol}",
                  $lineno);
              next;
          };
          $$token{$symbol}=$lineno;
          $$term{$symbol} = [ $_[1][0], $prec ];
          $$precedences{$symbol} = $prec;
      }
      ++$prec;
      undef
    }
	],
	[#Rule 33
		 'precedence_declarator', 1,
sub
#line 245 "etc/nonterminal_parser_grammar.yp"
{ [ 'LEFT', $_[1][1] ] }
	],
	[#Rule 34
		 'precedence_declarator', 1,
sub
#line 246 "etc/nonterminal_parser_grammar.yp"
{ [ 'RIGHT', $_[1][1] ] }
	],
	[#Rule 35
		 'precedence_declarator', 1,
sub
#line 247 "etc/nonterminal_parser_grammar.yp"
{ [ 'NONASSOC', $_[1][1] ] }
	],
	[#Rule 36
		 'precedence_declarator', 1,
sub
#line 248 "etc/nonterminal_parser_grammar.yp"
{ [ 'PRECEDENCE', $_[1][1] ] }
	],
	[#Rule 37
		 'generic_symlist', 1, undef
	],
	[#Rule 38
		 'generic_symlist', 2, undef
	],
	[#Rule 39
		 'generic_symlist_item', 1, undef
	],
	[#Rule 40
		 'generic_symlist_item', 1, undef
	],
	[#Rule 41
		 'tag', 1, undef
	],
	[#Rule 42
		 'tag', 1, undef
	],
	[#Rule 43
		 'tag', 1, undef
	],
	[#Rule 44
		 'token_decls', 1,
sub
#line 273 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[1],undef) }
	],
	[#Rule 45
		 'token_decls', 2,
sub
#line 274 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[2],$_[1]) }
	],
	[#Rule 46
		 'token_decls', 3,
sub
#line 275 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},@{_Typed($_[3],$_[2])}); $_[1] }
	],
	[#Rule 47
		 'token_decl_1', 1,
sub
#line 279 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1] ] }
	],
	[#Rule 48
		 'token_decl_1', 2,
sub
#line 280 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},$_[2]); $_[1] }
	],
	[#Rule 49
		 'token_decl', 3,
sub
#line 287 "etc/nonterminal_parser_grammar.yp"
{
        defined($_[3])
    and do {
        $$aliases{$_[3][0]} = $_[1][0];
        # Precedence declared on the alias before this, as in %left "+" before %token PLUS "+", belongs to the token
            defined($$precedences{$_[3][0]})
        and do {
            $$term{$_[1][0]} = $$term{$_[3][0]};
            $$precedences{$_[1][0]} = delete $$precedences{$_[3][0]};
            $$token{$_[1][0]} = $_[1][1];
        };
        delete $$term{$_[3][0]};
    };
    $_[1]
    }
	],
	[#Rule 50
		 'token_decl', 3,
sub
#line 308 "etc/nonterminal_parser_grammar.yp"
{
        exists($$terminal_values{$_[1][0]})
    and _SyntaxError(1,"Values for token $_[1][0] given twice",$_[1][1]);

    $$terminal_values{$_[1][0]} = $_[3];
    $_[1]
    }
	],
	[#Rule 51
		 'terminal_values', 3,
sub
#line 319 "etc/nonterminal_parser_grammar.yp"
{
      @{$_[2]} == 1
        ? { data => $_[2][0], type => 'simple' }
        : { data => $_[2], type => 'alternation' };
    }
	],
	[#Rule 52
		 'terminal_values', 3,
sub
#line 325 "etc/nonterminal_parser_grammar.yp"
{
      @{$_[2]} == 1 && $_[2][0] =~ /^".*[^\\]#/
        ? { data => $_[2][0], type => 'equivalence generator' }
        : { data => $_[2], type => 'equivalence alternation' };
    }
	],
	[#Rule 53
		 'terminal_values', 1,
sub
#line 331 "etc/nonterminal_parser_grammar.yp"
{
      { data => [ "\"$_[1][0]\"" ], type => 'equivalence alternation' };
    }
	],
	[#Rule 54
		 'terminal_values', 4,
sub
#line 335 "etc/nonterminal_parser_grammar.yp"
{
          $_[2][0] eq 'class'
      or  _SyntaxError(2,"Expected ( class Name ), found ( $_[2][0] $_[3][0] )",
            $_[2][1]);

      { data => [], class => $_[3][0], type => 'class' };
    }
	],
	[#Rule 55
		 'terminal_values', 4,
sub
#line 343 "etc/nonterminal_parser_grammar.yp"
{
          $_[2][0] eq 'class'
      or  _SyntaxError(2,"Expected [ class Name ], found [ $_[2][0] $_[3][0] ]",
            $_[2][1]);

      { data => [], class => $_[3][0], type => 'equivalence class' };
    }
	],
	[#Rule 56
		 'terminal_value_list', 1,
sub
#line 353 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1] ] }
	],
	[#Rule 57
		 'terminal_value_list', 3,
sub
#line 354 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},$_[3]); $_[1] }
	],
	[#Rule 58
		 'terminal_value', 1,
sub
#line 358 "etc/nonterminal_parser_grammar.yp"
{ $_[1][0] }
	],
	[#Rule 59
		 'terminal_value', 1,
sub
#line 359 "etc/nonterminal_parser_grammar.yp"
{ $_[1][0] }
	],
	[#Rule 60
		 'terminal_value', 1,
sub
#line 360 "etc/nonterminal_parser_grammar.yp"
{ $_[1][0] }
	],
	[#Rule 61
		 'terminal_value', 1,
sub
#line 361 "etc/nonterminal_parser_grammar.yp"
{ "\"$_[1][0]\"" }
	],
	[#Rule 62
		 'id', 1, undef
	],
	[#Rule 63
		 'id', 1, undef
	],
	[#Rule 64
		 'int_opt', 0, undef
	],
	[#Rule 65
		 'int_opt', 1,
sub
#line 372 "etc/nonterminal_parser_grammar.yp"
{
      _SyntaxError(0,"User-defined numeric token codes are not supported. ".
                     "The value \"$_[1][0]\" will be ignored",$_[1][1]);
      undef
    }
	],
	[#Rule 66
		 'alias', 0, undef
	],
	[#Rule 67
		 'alias', 1, undef
	],
	[#Rule 68
		 'alias', 1, undef
	],
	[#Rule 69
		 'token_decls_for_prec', 1,
sub
#line 387 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[1],undef) }
	],
	[#Rule 70
		 'token_decls_for_prec', 2,
sub
#line 388 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[2],$_[1]) }
	],
	[#Rule 71
		 'token_decls_for_prec', 3,
sub
#line 390 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},@{_Typed($_[3],$_[2])}); $_[1] }
	],
	[#Rule 72
		 'token_decl_for_prec_1', 1,
sub
#line 394 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1] ] }
	],
	[#Rule 73
		 'token_decl_for_prec_1', 2,
sub
#line 395 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},$_[2]); $_[1] }
	],
	[#Rule 74
		 'token_decl_for_prec', 2,
sub
#line 399 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 75
		 'token_decl_for_prec', 1,
sub
#line 401 "etc/nonterminal_parser_grammar.yp"
{
      # A token's alias, as in %left "+", stands for the token
      my $string = _StringAsId($_[1]);
      exists($$aliases{$$string[0]})
        ? [ $$aliases{$$string[0]}, $$string[1] ] : $string
    }
	],
	[#Rule 76
		 'symbol_decls', 1,
sub
#line 411 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[1],undef) }
	],
	[#Rule 77
		 'symbol_decls', 2,
sub
#line 412 "etc/nonterminal_parser_grammar.yp"
{ _Typed($_[2],$_[1]) }
	],
	[#Rule 78
		 'symbol_decls', 3,
sub
#line 413 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},@{_Typed($_[3],$_[2])}); $_[1] }
	],
	[#Rule 79
		 'symbols_1', 1,
sub
#line 418 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1] ] }
	],
	[#Rule 80
		 'symbols_1', 2,
sub
#line 419 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},$_[2]); $_[1] }
	],
	[#Rule 81
		 'equal_opt', 0, undef
	],
	[#Rule 82
		 'equal_opt', 1, undef
	],
	[#Rule 83
		 'string_content_opt', 0, undef
	],
	[#Rule 84
		 'string_content_opt', 1, undef
	],
	[#Rule 85
		 'grammar', 1, undef
	],
	[#Rule 86
		 'grammar', 2, undef
	],
	[#Rule 87
		 'rules_or_grammar_declaration', 1, undef
	],
	[#Rule 88
		 'rules_or_grammar_declaration', 2, undef
	],
	[#Rule 89
		 'rules_or_grammar_declaration', 3,
sub
#line 448 "etc/nonterminal_parser_grammar.yp"
{
      $_[0]->YYErrok
    }
	],
	[#Rule 90
		 'rules_or_grammar_declaration', 2,
sub
#line 452 "etc/nonterminal_parser_grammar.yp"
{
      $_[0]->YYErrok
    }
	],
	[#Rule 91
		 'rules', 2,
sub
#line 459 "etc/nonterminal_parser_grammar.yp"
{
      $first_lhs = $_[1][0] unless defined $first_lhs;

      # Named references, %empty, typed actions and predicates
      _Resolve_Rhs($_[1],$_)
        for grep { defined } @{$_[2]};

      # Parse::Yapp gives the last code array as a non-reference. Instead of
      #   [ ['SYMB',...], ['BRACED_CODE',...], ['SYMB',...], ['BRACED_CODE',['x',4]] ]
      # it has
      #   [ ['SYMB',...], ['BRACED_CODE',...], ['SYMB',...], 'x',4 ]

      my $code;

      for(my $i=0;$i<=$#{$_[2]};$i++)
      {
        unless (defined $_[2][$i])
        {
          splice(@{$_[2]},$i,1,[undef,undef]);
          next;
        }

        # Get the precedence, if any
        my $precedence = undef;

        for(my $j=0;$j<=$#{$_[2][$i]};$j++)
        {
          if ($_[2][$i][$j][0] eq 'PERCENT_PREC')
          {
            if(defined $precedence)
            {
              _SyntaxError(2,"\%prec can only appear once in a rule", $_[1][1]);
            }
            else
            {
              $precedence = $_[2][$i][$j][1];
              splice(@{$_[2][$i]},$j,1),
            }
          }
        }

        # Dereference last code block
        my $code_block_found = 0;

        if(@{$_[2][$i]} >= 1)
        {
          if ($_[2][$i][-1][0] eq 'BRACED_CODE')
          {
            $code_block_found = 1;
            # [ action, line, unaction, unaction line, pure ], from the action and its YAGG_UNDO block. YAGG_PURE in the
            # action, or a predicate, makes it pure.
            my @code_and_line_numbers = @{ $_[2][$i][-1][1] }[0,1];
            @code_and_line_numbers[2,3] = @{ $_[2][$i][-1][2] }[0,1]
              if defined $_[2][$i][-1][2];
            $code_and_line_numbers[4] = $_[2][$i][-1][1][4];
            splice(@{$_[2][$i]},-1,1,($precedence,\@code_and_line_numbers));
          }
        }

        # Append undef, undef if no code block was found
        push @{$_[2][$i]}, $precedence, undef unless $code_block_found;

        for(my $j=0;$j<=$#{$_[2][$i]}-2;$j++)
        {
          $_[2][$i][$j][0] = 'CODE' if $_[2][$i][$j][0] eq 'BRACED_CODE';
        }
      }

      _AddRules($_[1],$_[2]);
      undef;
    }
	],
	[#Rule 92
		 'rhses_1', 1,
sub
#line 533 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1] ] }
	],
	[#Rule 93
		 'rhses_1', 3,
sub
#line 534 "etc/nonterminal_parser_grammar.yp"
{ push(@{$_[1]},$_[3]); $_[1] }
	],
	[#Rule 94
		 'rhses_1', 2,
sub
#line 536 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 95
		 'rhs', 0,
sub
#line 551 "etc/nonterminal_parser_grammar.yp"
{ [] }
	],
	[#Rule 96
		 'rhs', 3,
sub
#line 553 "etc/nonterminal_parser_grammar.yp"
{
      push(@{$_[1]},[ 'SYMB', $_[2], $_[3] ]);
      $_[1];
    }
	],
	[#Rule 97
		 'rhs', 4,
sub
#line 558 "etc/nonterminal_parser_grammar.yp"
{
      my ($action, $unaction) = _Yagg_Macros($_[3]);
      _Check_Old_Unaction($_[1], $action);
      push(@{$_[1]}, [ 'BRACED_CODE', $action, $unaction, $_[4], $_[2] ] );
      $_[1];
    }
	],
	[#Rule 98
		 'rhs', 2,
sub
#line 565 "etc/nonterminal_parser_grammar.yp"
{
      push(@{$_[1]},[ 'PREDICATE', $_[2] ]);
      $_[1];
    }
	],
	[#Rule 99
		 'rhs', 2,
sub
#line 570 "etc/nonterminal_parser_grammar.yp"
{
      push(@{$_[1]},[ 'EMPTY', $_[2][1] ]);
      $_[1];
    }
	],
	[#Rule 100
		 'rhs', 3,
sub
#line 575 "etc/nonterminal_parser_grammar.yp"
{
                    # Like bison, only warn
                       	defined($$precedences{$_[3][0]})
                    or  _SyntaxError(0,"No precedence for symbol $_[3][0]",
                                         $_[3][1]);

                    ++$$precterm{$_[3][0]};
                    my $temp = $$precedences{$_[3][0]};

                    push(@{$_[1]}, [ 'PERCENT_PREC', $temp ] );
                    $_[1];
    }
	],
	[#Rule 101
		 'rhs', 3,
sub
#line 588 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 102
		 'rhs', 3,
sub
#line 589 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 103
		 'rhs', 3,
sub
#line 590 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 104
		 'rhs', 3,
sub
#line 591 "etc/nonterminal_parser_grammar.yp"
{ $_[1] }
	],
	[#Rule 105
		 'named_ref_opt', 0, undef
	],
	[#Rule 106
		 'named_ref_opt', 1, undef
	],
	[#Rule 107
		 'type_opt', 0, undef
	],
	[#Rule 108
		 'type_opt', 1, undef
	],
	[#Rule 109
		 'symbol', 1, undef
	],
	[#Rule 110
		 'symbol', 1,
sub
#line 607 "etc/nonterminal_parser_grammar.yp"
{
    if (exists $$aliases{$_[1][0]})
    {
      $_[1][0] = $$aliases{$_[1][0]};
    }
    else
    {
      # Must be a literal, in which case we don't touch it.
    }
    $_[1];
  }
	],
	[#Rule 111
		 'action', 1, undef
	],
	[#Rule 112
		 'string_as_id', 1,
sub
#line 626 "etc/nonterminal_parser_grammar.yp"
{ _StringAsId($_[1]) }
	],
	[#Rule 113
		 'string_as_id', 1, undef
	],
	[#Rule 114
		 'char_as_id', 1,
sub
#line 631 "etc/nonterminal_parser_grammar.yp"
{ _StringAsId($_[1]) }
	],
	[#Rule 115
		 'string_alias', 1, undef
	],
	[#Rule 116
		 'string_content', 1,
sub
#line 642 "etc/nonterminal_parser_grammar.yp"
{
      $_[1][0] =~ s/.(.*)./$1/;
      $_[1]
    }
	],
	[#Rule 117
		 'variable', 1, undef
	],
	[#Rule 118
		 'value', 0,
sub
#line 653 "etc/nonterminal_parser_grammar.yp"
{ [ '', undef, 'keyword' ] }
	],
	[#Rule 119
		 'value', 1,
sub
#line 654 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1][0], $_[1][1], 'keyword' ] }
	],
	[#Rule 120
		 'value', 1,
sub
#line 655 "etc/nonterminal_parser_grammar.yp"
{ [ substr($_[1][0],1,-1), $_[1][1], 'string' ] }
	],
	[#Rule 121
		 'value', 1,
sub
#line 656 "etc/nonterminal_parser_grammar.yp"
{ [ $_[1][0], $_[1][1], 'code' ] }
	],
	[#Rule 122
		 'epilogue_opt', 0, undef
	],
	[#Rule 123
		 'epilogue_opt', 2,
sub
#line 662 "etc/nonterminal_parser_grammar.yp"
{
      $epilogue=$_[2]
    }
	],
	[#Rule 124
		 'ID', 1,
sub
#line 667 "etc/nonterminal_parser_grammar.yp"
{
                    # Bison names can have dots and dashes, C++ names can't
                    $_[1][0] = _Mangle($_[1][0]);
                        exists($$syms{$_[1][0]})
                    or  do {
                        $$syms{$_[1][0]} = $_[1][1];
                        $$term{$_[1][0]} = undef;
                    };
                    $_[1]
             }
	]
],
                                  @_);
    bless($self,$class);
}

#line 679 "etc/nonterminal_parser_grammar.yp"

sub _Error
{
  my ($value) = $_[0]->YYCurval;

  my ($what) = $token ? "input: '$$value[0]'" : "end of input";

  _SyntaxError(1, "Unexpected $what", $$value[1]);
}

#-----------------------------------------------------------------------------------------------------------------------

sub _Lexer
{

  #At EOF
  pos($$input) >= length($$input)
    and return ('', [undef, -1]);

  #In Epilogue section
  $lexlevel > 1
    and do
  {
    my ($pos) = pos($$input);

    $lineno[0] = $lineno[1];
    $lineno[1] = -1;
    pos($$input) = length($$input);
    return ('EPILOGUE', [substr($$input, $pos), $lineno[0]]);
  };

  #Skip blanks
  $$input =~ m{\G((?:
                            \s+           # any white space char
                        |   \#[^\n]*\n    # Perl like comments
                        |   /\*.*?\*/     # C like comments
                        |   //[^\n]*\n    # C++ like comments
                        )+)}xsgc
    and do
  {
    my ($blanks) = $1;

    #Maybe At EOF
    pos($$input) >= length($$input)
      and return ('', [undef, -1]);

    $lineno[1] += $blanks =~ tr/\n//;
  };

  $lineno[0] = $lineno[1];

  # Tags. Any characters but <>, with nested pairs for C++ templates such as <std::vector<std::pair<int,int>>>
  $$input =~ /\G<\*>/gc
    and return ('TAG_ANY', ['*', $lineno[0]]);
  $$input =~ /\G<>/gc
    and return ('TAG_NONE', ['', $lineno[0]]);
  $$input =~ /\G<((?:[^<>]|<(?:[^<>]|<(?:[^<>]|<[^<>]*>)*>)*>)+)>/gc
    and do
  {
    my $type = $1;
    $lineno[1] += $type =~ tr/\n//;
    $type =~ s/^\s+|\s+$//g;
    return ('TYPE', [$type, $lineno[0]]);
  };

  # A translatable string, _("..."), which can be a token's alias
  $$input =~ /\G_\(\s*("(?:[^"\\]|\\\\|\\"|\\)+?")\s*\)/gc
    and return ('TSTRING', [$1, $lineno[0]]);

  # An identifier followed by a colon starts a rule, perhaps with a named reference between them: name[ref] :
  $$input =~ m{\G
                     ($id_re) #identifier
                     ((?:
                            \s+           # any white space char
                        |   \#[^\n]*\n    # Perl like comments
                        |   /\*.*?\*/     # C like comments
                        |   //[^\n]*\n    # C++ like comments
                        )*)
                     (?:\[\s*($id_re)\s*\]
                     ((?:
                            \s+           # any white space char
                        |   \#[^\n]*\n    # Perl like comments
                        |   /\*.*?\*/     # C like comments
                        |   //[^\n]*\n    # C++ like comments
                        )*))?
                     :        # colon
                 }xsgc
    and do
  {
    my ($name, $ref) = ($1, $3);
    my $blanks = $2 . (defined($4) ? $4 : '');

    $lineno[1] += $blanks =~ tr/\n//;

    return ('ID_COLON', [_Mangle($name), $lineno[0], $ref]);
  };

  $$input =~ /\G($id_re)/gc
    and do
  {
    $1 eq 'error'
      and do
    {
      return ('IDENT', ['error', $lineno[0]]);
    };
    return ('IDENT', [$1, $lineno[0]]);
  };

  # A named reference: symbol[name]
  $$input =~ /\G\[\s*($id_re)\s*\]/gc
    and return ('BRACKETED_ID', [$1, $lineno[0]]);

  $$input =~ /\G('(?:[^'\\]|\\\\|\\'|\\)+?')/gc
    and do
  {
    $1 eq "'error'"
      and do
    {
      _SyntaxError(0, "Literal 'error' " . "will be treated as error token", $lineno[0]);
      return ('IDENT', ['error', $lineno[0]]);
    };
    return ('CHAR', [$1, $lineno[0]]);
  };

  $$input =~ /\G("(?:[^"\\]|\\\\|\\"|\\)+?")/gc
    and do
  {
    $1 eq '"error"'
      and do
    {
      _SyntaxError(0, 'Literal "error" ' . "will be treated as error token", $lineno[0]);
      return ('IDENT', ['error', $lineno[0]]);
    };
    return ('STRING', [$1, $lineno[0]]);
  };

  $$input =~ /\G(%%)/gc
    and do
  {
    ++$lexlevel;
    return ($1, [$1, $lineno[0]]);
  };

  $$input =~ /\G\{/gc
    and do
  {
    my $code = _BracedCode();

    return ('BRACED_CODE', [$code, $lineno[0]]);
  };

  # A semantic predicate: %?{ expression }
  $$input =~ /\G%\?\s*\{/gc
    and do
  {
    my $line = $lineno[0];
    return ('PREDICATE', [_BracedCode(), $line]);
  };

  $$input =~ /\G%\{/gc
    and do
  {
    my $code;

    my $from = pos($$input);
    my $to;

    while (
      $$input =~ m{\G(.*?
                                     (?:
                                         \#[^\n]*\n    # Perl like comments
                                       | /\*.*?\*/     # C like comments
                                       | //[^\n]*\n    # C++ like comments
                                       | (%\}|$)         # Our match or EOF
                                     )
                                 )}xsgc
      )
    {
      if (defined $2)
      {
        if ($2 eq '%}')
        {
          $to = pos($$input) - 2;
        }
        else
        {
          $to = length $$input;
          _SyntaxError(2, "Unmatched \%{ opened line $lineno[0]", -1);
        }

        last;
      }
    }

    $code = substr($$input, $from, $to - $from);

    $lineno[1] += $code =~ tr/\n//;
    return ('PROLOGUE', [$code, $lineno[0]]);
  };

  # yagg 1's mark for an action with no side effects
  $$input =~ /\G%pure(?![-_\w])/gc
    and _SyntaxError(
    2,
    "\%pure is no longer supported. Write YAGG_PURE; in the action instead, and #define YAGG_PURE as nothing for bison",
    $lineno[0]);

  # Directives. Like bison, a directive's name must not run on into more of a name, so that %token doesn't match the
  # start of %token-table.
  $$input =~ /\G%([A-Za-z][-\w]*)/gc
    and do
  {
    my $name = $1;
    (my $canonical = $name) =~ tr/_/-/;

    exists($directives{$canonical})
      or _SyntaxError(2, "Invalid directive: \%$name", $lineno[0]);

    return ($directives{$canonical}, ["\%$name", $lineno[0]]);
  };

  $$input =~ /\G0[xX]([0-9A-Fa-f]+)/gc
    and return ('INT', [hex($1), $lineno[0]]);
  $$input =~ /\G([0-9]+)/gc
    and return ('INT', [$1, $lineno[0]]);

  $$input =~ /\G=/gc
    and return ('EQUAL', [undef, $lineno[0]]);
  $$input =~ /\G;/gc
    and return ('SEMICOLON', [undef, $lineno[0]]);
  $$input =~ /\G\|/gc
    and return ('PIPE', [undef, $lineno[0]]);

  $$input =~ /\G(.)/sg
    or die "Parse::Yapp::Grammar::Parse: Match (.) failed: report as a BUG";

  $1 eq "\n"
    and ++$lineno[1];

  ($1, [$1, $lineno[0]]);

}

#-----------------------------------------------------------------------------------------------------------------------

# Reads { ... } code after the opening brace, returning what's between the braces
sub _BracedCode
{
  my $level = 1;
  my $from = pos($$input);
  my $to;

  while (
    $$input =~ /\G(.*?
                           (?:
                               \#[^\n]*\n    # Perl like comments
                             | \/\*.*?\*\/     # C like comments
                             | \/\/[^\n]*\n    # C++ like comments
                             | (?<!\\)'.*?(?<!\\)'  # Single-quoted strings
                             | (?<!\\)".*?(?<!\\)"  # Double-quoted strings
                             | ([{}]|$)         # Our match or EOF
                           )
                        )/xsgc
    )
  {
    if (defined $2)
    {
      if ($2 eq '}')
      {
        $level--;

        unless ($level)
        {
          $to = pos($$input) - 1;
          last;
        }
      }
      elsif ($2 eq '{')
      {
        $level++;
      }
      else
      {
        $to = length $$input;
        _SyntaxError(2, "Unmatched { opened line $lineno[0]", -1);
        last;
      }
    }
  }

  my $code = substr($$input, $from, $to - $from);

  $lineno[1] += $code =~ tr/\n//;

  return $code;
}

#-----------------------------------------------------------------------------------------------------------------------

# Handles yagg's macros in an action: splits its YAGG_UNDO { ... } block, which can be anywhere in it, from the action,
# and finds YAGG_PURE, which says the action changes nothing but $$. Line breaks in the block are kept in the action, so
# that its line numbers still match the file. Returns the action as [ code, line, undef, undef, pure ] and the unaction
# as [ code, line ], or undef if there is none. For bison, the user defines YAGG_UNDO as if (0) and YAGG_PURE as
# nothing.
sub _Yagg_Macros
{
  my ($code, $line) = @{$_[0]};

  my $skip = qr{ "(?:[^"\\]|\\.)*" | '(?:[^'\\]|\\.)*'
                 | /\*.*?\*/ | //[^\n]* }xs;

  my ($action, $undo, $pure, $after) = ('', undef, 0, undef);
  pos($code) = 0;

  while (pos($code) < length $code)
  {
    $code =~ /\G($skip)/gc
      and do { $action .= $1; next };

    $code =~ /\G\bYAGG_PURE\b/gc
      and do { $pure = 1; next };

    $code =~ /\G\bYAGG_UNDO\b/gc
      and do
    {
      defined($undo)
        and _SyntaxError(2, "An action can have only one YAGG_UNDO block", $line + ($action =~ tr/\n//));

      my $undo_line = $line + ($action =~ tr/\n//);
      my $rest = substr($code, pos($code));

      # The block's braces, skipping comments and strings in it
      $rest =~ /\A((?:\s|$skip)*)\{/gc
        or _SyntaxError(2, "YAGG_UNDO must be followed by a { ... } block", $undo_line);
      my $before = $1;
      my $depth = 1;
      my $start = pos($rest);
      while ($depth > 0)
      {
        $rest =~ /\G(?:$skip|[^{}"'\/]+|\/)/gc
          and next;
        $rest =~ /\G\{/gc
          and do { ++$depth; next };
        $rest =~ /\G\}/gc
          and do { --$depth; next };
        _SyntaxError(2, "Unmatched { in YAGG_UNDO", $undo_line);
      }

      $undo = [substr($rest, $start, pos($rest) - $start - 1), $undo_line + ($before =~ tr/\n//)];
      $after = substr($rest, pos($rest));
      $action .= "\n" x (substr($code, pos($code), length($code) - length($after) - pos($code)) =~ tr/\n//);
      pos($code) = length($code) - length($after);
      next;
    };

    $code =~ /\G([A-Za-z_]\w*|[^"'\/A-Za-z_]+|.)/gcs
      and do
    {
      $action .= $1;
    };
  }

  return ([$action, $line, undef, undef, $pure], $undo);
}

#-----------------------------------------------------------------------------------------------------------------------

# In yagg 1, a second block right after an action was its unaction. Now, as in bison, the first is a mid-rule action.
# That is only certainly a mistake when the second block reads m_error_occurred, which only an unaction can use, so only
# then is there an error.
sub _Check_Old_Unaction
{
  my ($rhs, $action) = @_;

  @$rhs and $$rhs[-1][0] eq 'BRACED_CODE'
    or return;

  (my $code = $$action[0]) =~ s{ "(?:[^"\\]|\\.)*" | '(?:[^'\\]|\\.)*'
                                 | /\*.*?\*/ | //[^\n]* }{}xsg;

  $code =~ /\bm_error_occurred\b/
    and _SyntaxError(
    1,
    "This block reads m_error_occurred, as an unaction in yagg 1 did, but it follows another block, which "
      . "makes that a mid-rule action, as in bison. Put the unaction in the action as YAGG_UNDO { ... }",
    $$action[1]);
}

#-----------------------------------------------------------------------------------------------------------------------

sub _SyntaxError
{
  my ($level, $message, $lineno) = @_;

  $message =
    "*" . ['Warning', 'Error', 'Fatal']->[$level] . "* $message, at " . ($lineno < 0 ? "eof" : "line $lineno") . ".\n";

  $level > 1
    and die $message;

  warn $message;

  $level > 0
    and ++$nberr;

  $nberr == 20
    and die "*Fatal* Too many errors detected.\n";
}

#-----------------------------------------------------------------------------------------------------------------------

# Warns once for each directive that only changes the parser bison writes
sub _Ignored
{
  my $directive = shift;
  my ($name, $lineno) = @$directive;

  $$ignored{$name}++
    or _SyntaxError(0, "Parser option \"$name\" is not supported. " . "It will be ignored", $lineno);
  undef;
}

#-----------------------------------------------------------------------------------------------------------------------

# %define variable value. Only api.value.type matters to yagg.
sub _Define
{
  my ($variable, $value) = @_;

  $$variable[0] eq 'api.value.type'
    and $value_type = $$value[2] eq 'code' ? "{$$value[0]}" : $$value[0];
  undef;
}

#-----------------------------------------------------------------------------------------------------------------------

# %code [qualifier] { code }: like %{ %}, but %code top goes first
sub _Code
{
  my ($qualifier, $code) = @_;

  defined($qualifier)
    and $$qualifier[0] eq 'top'
    and do
  {
    unshift(@$declarations, $code);
    return undef;  ## no critic (ProhibitExplicitReturnUndef)
  };

  push(@$declarations, $code);
  undef;
}

#-----------------------------------------------------------------------------------------------------------------------

# [ [ symbol, line ], ... ] to [ [ symbol, line, type ], ... ]
sub _Typed
{
  my ($symbols, $type) = @_;

  [map { [@$_[0, 1], defined($type) ? $$type[0] : undef] } @$symbols];
}

#-----------------------------------------------------------------------------------------------------------------------

# Bison names can have dots and dashes, which C++ names can't
sub _Mangle
{
  my $name = shift;

  $name =~ s/\./_dot_/g;
  $name =~ s/-/_dash_/g;
  $name;
}

#-----------------------------------------------------------------------------------------------------------------------

# Turns the items of a rhs into the ones the rules action knows: resolves named references in the code, checks %empty,
# makes predicates into actions, and drops names and types.
sub _Resolve_Rhs
{
  my ($lhs, $rhs) = @_;
  my ($lhs_name, $lhs_line, $lhs_ref) = @$lhs;

  # Bison's named references: explicit names from [name], and the names of the symbols themselves
  my (%explicit, %implicit);
  my $position = 0;
  my $has_symbols = 0;

  for my $item (@$rhs)
  {
    my $kind = $$item[0];

    $kind eq 'SYMB'
      and do
    {
      ++$position;
      ++$has_symbols;
      push(@{$implicit{$$item[1][0]}}, $position);
      push(@{$explicit{$$item[2][0]}}, $position) if defined $$item[2];
      next;
    };

    ($kind eq 'BRACED_CODE' or $kind eq 'PREDICATE')
      and do
    {
      ++$position;
      push(@{$explicit{$$item[3][0]}}, $position)
        if $kind eq 'BRACED_CODE' && defined $$item[3];
      next;
    };
  }

  my $resolve = sub
  {
    my ($sigil, $tag, $name, $line) = @_;

    my @found;
    if (exists $explicit{$name})
    {
      @found = @{$explicit{$name}};
    }
    else
    {
      @found = @{$implicit{_Mangle($name)} || []};
      push(@found, '$') if _Mangle($name) eq $lhs_name;
    }

    push(@found, '$') if defined($lhs_ref) && $name eq $lhs_ref;

    @found == 0
      and _SyntaxError(2, "Invalid reference: $sigil$name", $line);
    @found > 1
      and _SyntaxError(2, "Ambiguous reference: $sigil$name", $line);

    return $sigil . (defined($tag) ? $tag : '') . $found[0];
  };

  my $translate = sub
  {
    my $code = shift;

    defined($code)
      or return $code;

    my $line = $$code[1];
    my $text = $$code[0];

    # Skip strings, characters and comments
    $text =~ s{
            ("(?:[^"\\]|\\.)*")
          | ('(?:[^'\\]|\\.)*')
          | (/\*.*?\*/)
          | (//[^\n]*)
          | ([\$\@])(<[^<>]*(?:<[^<>]*>[^<>]*)*>)?
              (?:\[\s*([.A-Za-z_][-.\w]*)\s*\]|([A-Za-z_]\w*))
        }{
            defined($5) ? $resolve->($5,$6,defined($7) ? $7 : $8,$line)
                        : join('',grep { defined } $1,$2,$3,$4)
        }gsex;

    return [$text, @$code[1 .. $#$code]];
  };

  my @result;
  my $position_now = 0;

  for my $item (@$rhs)
  {
    my $kind = $$item[0];

    $kind eq 'SYMB'
      and do
    {
      ++$position_now;
      push(@result, ['SYMB', $$item[1]]);
      next;
    };

    $kind eq 'BRACED_CODE'
      and do
    {
      ++$position_now;
      # A <type>{ } action is a typed mid-rule action. _AddRules gives its nonterminal the type.
      push(@result,
        ['BRACED_CODE', $translate->($$item[1]), $translate->($$item[2]), defined($$item[4]) ? $$item[4][0] : undef]);
      next;
    };

    $kind eq 'PREDICATE'
      and do
    {
      ++$position_now;
      # yagg drops a string as soon as its predicate is false. A predicate changes nothing, so it needs no fork.
      my ($code, $line) = @{$$item[1]};
      push(@result, ['BRACED_CODE', ["if (!($code)) yyerror(\"semantic predicate failed\");", $line, undef, undef, 1]]);
      next;
    };

    $kind eq 'EMPTY'
      and do
    {
      $has_symbols
        and _SyntaxError(1, "\%empty on non-empty rule", $$item[1]);
      next;
    };

    push(@result, $item);
  }

  @$rhs = @result;
}

#-----------------------------------------------------------------------------------------------------------------------

# Whether a code item is the last action or predicate in the rhs, with no symbol after it
sub _Is_Last_Action
{
  my ($rhs, $item) = @_;

  my $seen = 0;
  for my $other (@$rhs)
  {
    if ($other == $item) { $seen = 1; next }
    $seen
      and ($$other[0] eq 'SYMB'
      or $$other[0] eq 'BRACED_CODE'
      or $$other[0] eq 'PREDICATE')
      and return 0;
  }

  1;
}

#-----------------------------------------------------------------------------------------------------------------------

# The action of a mid-rule action's nonterminal, [ action, line, unaction, unaction line, pure ]. It can read the values
# of the symbols before it, set its own $$, and be typed with <type>{ } or $<type>$.
sub _Mid_Rule_Action
{
  my ($name, $value, $unaction, $tag, $previous) = @_;
  my ($code, $line) = @$value;

  $code =~ /\$(?:<[^>]*>)?(-\d+|0)\b/
    and _SyntaxError(2, "\$$1 refers to a symbol before the rule, which " . "isn't supported", $line);

  for my $n ($code =~ /\$(?:<[^>]*>)?(\d+)\b/g)
  {
    $n > @$previous
      and _SyntaxError(2, "\$$n in a mid-rule action refers to a symbol " . "after it", $line);
  }

  # $<type>$ types the action's value, like <type>{ }
  while ($code =~ s/\$<\s*([^>]*?)\s*>\$/\$\$/)
  {
    defined($tag) && $tag ne $1
      and _SyntaxError(2, "Mid-rule action has two types, <$tag> and <$1>", $line);
    $tag = $1;
  }

  _SetType($name, $tag);

  $code = _Mid_Rule_Tags($code, $previous, $line);

  # A predicate's action is marked pure, as element 4
  my @action = @$value;
  $action[0] = $code;
  @action[2, 3] = @{$unaction}[0, 1] if defined $unaction;
  \@action;
}

#-----------------------------------------------------------------------------------------------------------------------

# $<type>n, where symbol n is a mid-rule action, gives that action the type and becomes $n. Other $<type>n are left
# alone.
sub _Mid_Rule_Tags
{
  my ($code, $symbols, $line) = @_;

  defined($code)
    or return $code;

  $code =~ s{\$<\s*([^>]*?)\s*>(\d+)\b}{
        my ($tag, $n) = ($1, $2);
        my $symbol = $n >= 1 ? $$symbols[$n - 1] : undef;
        if (defined($symbol) && $symbol =~ /^yagg_mid_rule_/) {
                exists($$types{$symbol}) && $$types{$symbol} ne $tag
            and _SyntaxError(2,"Mid-rule action has two types, ".
                               "<$$types{$symbol}> and <$tag>",$line);
            _SetType($symbol,$tag);
            "\$$n";
        }
        else {
            "\$<$tag>$n";
        }
    }ge;

  $code;
}

#-----------------------------------------------------------------------------------------------------------------------

# A string or character literal used as a symbol: we have to keep the quotes
sub _StringAsId
{
  my ($string) = @_;
  my ($name) =
    exists($$aliases{$$string[0]})
    ? $$aliases{$$string[0]}
    : $$string[0];
  exists($$syms{$name})
    or do
  {
    $$syms{$name} = $$string[1];
    $$term{$name} = undef;
  };
  $string;
}

#-----------------------------------------------------------------------------------------------------------------------

# Records a <type> from %token, %type, %left, %right or %nonassoc
sub _SetType
{
  my ($symbol, $type) = @_;
  defined($type)
    or return;
  $$types{$symbol} = $type;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _AddRules
{
  my ($lhs, $lineno) = @{$_[0]};
  my ($rhss) = $_[1];

  ref($$term{$lhs})
    and do
  {
    my ($where) = exists($$token{$lhs}) ? $$token{$lhs} : $$syms{$lhs};
    _SyntaxError(1, "Non-terminal $lhs previously " . "declared as token line $where", $lineno);
    return;
  };

  # As in yacc and bison, a nonterminal's rules can be split into several groups: a : x ; b : y ; a : z ;
  ref($$nterm{$lhs})
    or do
  {
    $$syms{$lhs} = $lineno;  #Say it's declared here
    delete($$term{$lhs});  #No more a terminal
    $$nterm{$lhs} = [];  #It's a non-terminal now
  };

  my ($epsrules) = 0;  #To issue a warning if more than one epsilon rule

  for my $rhs (@$rhss)
  {
    my ($tmprule) = [$lhs, [], splice(@$rhs, -2)];  #Init rule

    @$rhs
      or do
    {
      ++$$nullable{$lhs};
      ++$epsrules;
    };

    for (0 .. $#$rhs)
    {
      my ($what, $value, $unaction, $tag) = @{$$rhs[$_]};

      $what eq 'CODE'
        and do
      {
        # The name of a mid-rule action's nonterminal becomes a C++ class name, so it must be an identifier
        my ($name) = 'yagg_mid_rule_' . ++$labelno . "_$_";
        my $action = _Mid_Rule_Action($name, $value, $unaction, $tag, $$tmprule[1]);
        # The enclosing rule and how many symbols come before the action in it, whose values it can read as $1, $2 and
        # so on. yagg renames symbols in rules later, such as literals.
        push(@$rules, [$name, [], undef, $action, [$tmprule, scalar(@{$$tmprule[1]})]]);
        push(@{$$tmprule[1]}, $name);
        next;
      };
      push(@{$$tmprule[1]}, $$value[0]);
    }
    # $<type>n for a mid-rule action gives it that type
    defined($$tmprule[3])
      and $$tmprule[3][0] = _Mid_Rule_Tags($$tmprule[3][0], $$tmprule[1], $$tmprule[3][1]);
    push(@$rules, $tmprule);
    push(@{$$nterm{$lhs}}, $#$rules);
  }

  $epsrules > 1
    and _SyntaxError(0, "More than one empty rule for symbol $lhs", $lineno);
}

#-----------------------------------------------------------------------------------------------------------------------

sub Parse
{
  my ($self) = shift;

  @_ > 0
    or croak("No input grammar\n");

  my ($parsed) = {};

  $input = \$_[0];

  $lexlevel = 0;
  @lineno = (1, 1);
  $nberr = 0;
  $prec = 0;
  $labelno = 0;

  $declarations = ();
  $epilogue = "";

  $syms = {};
  $token = {};
  $term = {};
  $precedences = {};
  $nterm = {};
  $rules = [undef];  #reserve slot 0 for start rule
  $precterm = {};

  $start = "";
  $nullable = {};
  $aliases = {};
  $terminal_values = {};
  $expect = 0;
  $first_lhs = undef;
  $types = {};
  $union = undef;
  $value_type = undef;
  $ignored = {};
  $other_starts = [];

  pos($$input) = 0;


  $self->YYParse(yylex => \&_Lexer, yyerror => \&_Error);

  $nberr
    and _SyntaxError(2, "Errors detected: No output", -1);

  @$parsed{
    'HEAD', 'TAIL', 'RULES', 'NTERM', 'TERM', 'NULL', 'PREC', 'SYMS', 'START', 'EXPECT', 'TYPES', 'UNION',
    'VALUE_TYPE', 'OTHER_STARTS', 'TERMINAL_VALUES', 'ALIASES'
    }

    = (
    $declarations, $epilogue, $rules, $nterm, $term, $nullable,
    $precterm, $syms, $start, $expect, $types, $union,
    $value_type, $other_starts, $terminal_values, $aliases
    );

  undef($input);
  undef($lexlevel);
  undef(@lineno);
  undef($nberr);
  undef($prec);
  undef($labelno);

  undef($declarations);
  undef($epilogue);

  undef($syms);
  undef($token);
  undef($term);
  undef($precedences);
  undef($nterm);
  undef($rules);
  undef($precterm);

  undef($start);
  undef($nullable);
  undef($aliases);
  undef($expect);
  undef($first_lhs);
  undef($types);
  undef($union);
  undef($value_type);
  undef($ignored);
  undef($other_starts);

  $parsed;
}

1;

__END__

# --------------------------------------------------------------------------

=head1 NAME

yagg::NonterminalParser - An internal class for the yagg parser.

=over 4

=item new()

=item Parse()

=back

=cut

1;
