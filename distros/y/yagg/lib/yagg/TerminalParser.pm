####################################################################
#
#    This file was generated using Parse::Yapp version 1.21.
#
#        Don't edit this file, use source file instead.
#
#             ANY CHANGE MADE HERE WILL BE LOST !
#
####################################################################
package yagg::TerminalParser;
use vars qw ( @ISA );
use strict;

@ISA= qw ( Parse::Yapp::Driver );
use Parse::Yapp::Driver;

#line 1 "etc/terminal_parser_grammar.yp"

# (c) Copyright David Coppit 2004, all rights reserved. (See COPYRIGHT in the yagg documentation for use and
# distribution rights.)
#
# Written by David Coppit <david@coppit.org>
#
# This grammar is based on that of Flex 2.54.
#line 10 "etc/terminal_parser_grammar.yp"

# The number of equal steps a float range with no step is cut into
my $DEFAULT_FLOAT_INTERVALS = 100;

use Carp;

my ($input, $lexlevel, $lineno, $old_lineno, $number_of_errors, $context);

# Where bare values can be: inside a ( | ) or [ | ] list, and at the start of a rule's pattern
my ($in_list, $at_pattern, $last_token);

my ($token);

my (%TERMINALS, %OPTIONS, @PROLOGUES, $EPILOGUE);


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
			'declarations' => 1,
			'goal' => 2
		}
	},
	{#State 1
		ACTIONS => {
			'PROLOGUE' => 4,
			"%%" => 5,
			'OPTION_OP' => 7
		},
		GOTOS => {
			'options' => 6,
			'declaration' => 3
		}
	},
	{#State 2
		ACTIONS => {
			'' => 8
		}
	},
	{#State 3
		DEFAULT => -2
	},
	{#State 4
		DEFAULT => -5
	},
	{#State 5
		ACTIONS => {
			'GENERATOR_STRING' => 16,
			"[" => 10,
			'EOF_OP' => 11,
			'CLASS' => 9,
			'CHAR' => 20,
			"(" => 25,
			'NUMBER' => 14,
			'RANGE' => 18,
			'STRING' => 21
		},
		GOTOS => {
			'alternation_generator' => 19,
			'rules' => 15,
			'rule' => 22,
			'value' => 13,
			'equivalence_generator' => 24,
			'simple_alternation' => 12,
			'equivalence_alternation' => 23,
			'pattern' => 17
		}
	},
	{#State 6
		DEFAULT => -4
	},
	{#State 7
		DEFAULT => -8,
		GOTOS => {
			'optionlist' => 26
		}
	},
	{#State 8
		DEFAULT => 0
	},
	{#State 9
		ACTIONS => {
			'IDENTIFIER' => 27
		}
	},
	{#State 10
		ACTIONS => {
			'CHAR' => 20,
			'CLASS' => 32,
			'GENERATOR_STRING' => 28,
			'STRING' => 21,
			'NUMBER' => 14
		},
		GOTOS => {
			'alternation_value' => 31,
			'value' => 30,
			'alternation' => 29
		}
	},
	{#State 11
		DEFAULT => -17
	},
	{#State 12
		DEFAULT => -19
	},
	{#State 13
		DEFAULT => -18
	},
	{#State 14
		DEFAULT => -36
	},
	{#State 15
		ACTIONS => {
			'STRING' => 21,
			'NUMBER' => 14,
			'GENERATOR_STRING' => 16,
			'RANGE' => 18,
			"(" => 25,
			'CLASS' => 9,
			"[" => 10,
			'EOF_OP' => 11,
			"%%" => 35,
			'CHAR' => 20
		},
		DEFAULT => -37,
		GOTOS => {
			'alternation_generator' => 19,
			'value' => 13,
			'rule' => 34,
			'equivalence_generator' => 24,
			'epilogue_opt' => 33,
			'equivalence_alternation' => 23,
			'pattern' => 17,
			'simple_alternation' => 12
		}
	},
	{#State 16
		DEFAULT => -34
	},
	{#State 17
		ACTIONS => {
			'RETURN' => 36,
			"{" => 37
		}
	},
	{#State 18
		DEFAULT => -23
	},
	{#State 19
		DEFAULT => -22
	},
	{#State 20
		DEFAULT => -35
	},
	{#State 21
		DEFAULT => -33
	},
	{#State 22
		DEFAULT => -11
	},
	{#State 23
		DEFAULT => -20
	},
	{#State 24
		DEFAULT => -21
	},
	{#State 25
		ACTIONS => {
			'STRING' => 21,
			'NUMBER' => 14,
			'CHAR' => 20,
			'GENERATOR_STRING' => 38
		},
		GOTOS => {
			'alternation_value' => 31,
			'value' => 30,
			'alternation' => 39
		}
	},
	{#State 26
		ACTIONS => {
			'OPT_PREFIX' => 40
		},
		DEFAULT => -6,
		GOTOS => {
			'option' => 41
		}
	},
	{#State 27
		DEFAULT => -24
	},
	{#State 28
		ACTIONS => {
			"]" => 42
		},
		DEFAULT => -34
	},
	{#State 29
		ACTIONS => {
			"]" => 44,
			"|" => 43
		}
	},
	{#State 30
		DEFAULT => -32
	},
	{#State 31
		ACTIONS => {
			"|" => 45
		}
	},
	{#State 32
		ACTIONS => {
			'IDENTIFIER' => 46
		}
	},
	{#State 33
		DEFAULT => -1
	},
	{#State 34
		DEFAULT => -10
	},
	{#State 35
		ACTIONS => {
			'EPILOGUE' => 47
		}
	},
	{#State 36
		ACTIONS => {
			"(" => 51,
			'IDENTIFIER' => 48
		},
		GOTOS => {
			'terminal_name' => 49,
			'returned_name' => 50
		}
	},
	{#State 37
		ACTIONS => {
			'RETURN' => 52
		}
	},
	{#State 38
		ACTIONS => {
			")" => 53
		},
		DEFAULT => -34
	},
	{#State 39
		ACTIONS => {
			")" => 54,
			"|" => 43
		}
	},
	{#State 40
		ACTIONS => {
			"=" => 55
		}
	},
	{#State 41
		DEFAULT => -7
	},
	{#State 42
		DEFAULT => -30
	},
	{#State 43
		ACTIONS => {
			'NUMBER' => 14,
			'STRING' => 21,
			'GENERATOR_STRING' => 16,
			'CHAR' => 20
		},
		GOTOS => {
			'alternation_value' => 56,
			'value' => 30
		}
	},
	{#State 44
		DEFAULT => -29
	},
	{#State 45
		ACTIONS => {
			'NUMBER' => 14,
			'STRING' => 21,
			'GENERATOR_STRING' => 16,
			'CHAR' => 20
		},
		GOTOS => {
			'value' => 30,
			'alternation_value' => 57
		}
	},
	{#State 46
		ACTIONS => {
			"]" => 58
		}
	},
	{#State 47
		DEFAULT => -38
	},
	{#State 48
		DEFAULT => -16
	},
	{#State 49
		DEFAULT => -14
	},
	{#State 50
		ACTIONS => {
			";" => 59
		}
	},
	{#State 51
		ACTIONS => {
			'IDENTIFIER' => 48
		},
		GOTOS => {
			'terminal_name' => 60
		}
	},
	{#State 52
		ACTIONS => {
			'IDENTIFIER' => 48,
			"(" => 51
		},
		GOTOS => {
			'returned_name' => 61,
			'terminal_name' => 49
		}
	},
	{#State 53
		DEFAULT => -31
	},
	{#State 54
		DEFAULT => -28
	},
	{#State 55
		ACTIONS => {
			'STRING' => 62
		}
	},
	{#State 56
		DEFAULT => -27
	},
	{#State 57
		DEFAULT => -26
	},
	{#State 58
		DEFAULT => -25
	},
	{#State 59
		DEFAULT => -13
	},
	{#State 60
		ACTIONS => {
			")" => 63
		}
	},
	{#State 61
		ACTIONS => {
			";" => 64
		}
	},
	{#State 62
		DEFAULT => -9
	},
	{#State 63
		DEFAULT => -15
	},
	{#State 64
		ACTIONS => {
			"}" => 65
		}
	},
	{#State 65
		DEFAULT => -12
	}
],
                                  yyrules  =>
[
	[#Rule 0
		 '$start', 2, undef
	],
	[#Rule 1
		 'goal', 4, undef
	],
	[#Rule 2
		 'declarations', 2, undef
	],
	[#Rule 3
		 'declarations', 0, undef
	],
	[#Rule 4
		 'declaration', 1, undef
	],
	[#Rule 5
		 'declaration', 1,
sub
#line 39 "etc/terminal_parser_grammar.yp"
{ push @PROLOGUES,$_[1]; undef }
	],
	[#Rule 6
		 'options', 2, undef
	],
	[#Rule 7
		 'optionlist', 2, undef
	],
	[#Rule 8
		 'optionlist', 0, undef
	],
	[#Rule 9
		 'option', 3,
sub
#line 50 "etc/terminal_parser_grammar.yp"
{
                          $_[3][0] =~ /^"(.*)"$/;
                          $OPTIONS{'prefix'} = $1;
                        }
	],
	[#Rule 10
		 'rules', 2, undef
	],
	[#Rule 11
		 'rules', 1, undef
	],
	[#Rule 12
		 'rule', 6,
sub
#line 63 "etc/terminal_parser_grammar.yp"
{
                          if (exists $TERMINALS{$_[4][0]})
                          {
                             _SyntaxError(0, "Terminal $_[4][0] multiply defined. Ignoring this definition.",
                                $_[4][1]);
                             return;
                          }

                          $TERMINALS{$_[4][0]} = $_[1];
			}
	],
	[#Rule 13
		 'rule', 4,
sub
#line 75 "etc/terminal_parser_grammar.yp"
{
                          if (exists $TERMINALS{$_[3][0]})
                          {
                             _SyntaxError(0, "Terminal $_[3][0] multiply defined. Ignoring this definition.",
                                $_[3][1]);
                             return;
                          }

                          $TERMINALS{$_[3][0]} = $_[1];
			}
	],
	[#Rule 14
		 'returned_name', 1, undef
	],
	[#Rule 15
		 'returned_name', 3,
sub
#line 91 "etc/terminal_parser_grammar.yp"
{
                          $_[2]
			}
	],
	[#Rule 16
		 'terminal_name', 1,
sub
#line 100 "etc/terminal_parser_grammar.yp"
{
                          $_[1][0] =~ s/\./_dot_/g;
                          $_[1][0] =~ s/-/_dash_/g;
                          $_[1]
			}
	],
	[#Rule 17
		 'pattern', 1,
sub
#line 109 "etc/terminal_parser_grammar.yp"
{
                          {data => '""',type => 'simple'};
			}
	],
	[#Rule 18
		 'pattern', 1,
sub
#line 114 "etc/terminal_parser_grammar.yp"
{
                          {data => $_[1][0],type => 'simple'};
			}
	],
	[#Rule 19
		 'pattern', 1,
sub
#line 119 "etc/terminal_parser_grammar.yp"
{
                          $_[1];
			}
	],
	[#Rule 20
		 'pattern', 1,
sub
#line 124 "etc/terminal_parser_grammar.yp"
{
                          $_[1];
			}
	],
	[#Rule 21
		 'pattern', 1,
sub
#line 129 "etc/terminal_parser_grammar.yp"
{
                          $_[1];
			}
	],
	[#Rule 22
		 'pattern', 1,
sub
#line 134 "etc/terminal_parser_grammar.yp"
{
                          $_[1];
			}
	],
	[#Rule 23
		 'pattern', 1,
sub
#line 139 "etc/terminal_parser_grammar.yp"
{
                          $_[1][0];
			}
	],
	[#Rule 24
		 'pattern', 2,
sub
#line 144 "etc/terminal_parser_grammar.yp"
{
                          {data => [], class => $_[2][0], type => 'class'};
			}
	],
	[#Rule 25
		 'pattern', 4,
sub
#line 149 "etc/terminal_parser_grammar.yp"
{
                          {data => [], class => $_[3][0],
                            type => 'equivalence class'};
			}
	],
	[#Rule 26
		 'alternation', 3,
sub
#line 157 "etc/terminal_parser_grammar.yp"
{
                          { data => [$_[1][0],$_[3][0]],type => 'alternation'};
			}
	],
	[#Rule 27
		 'alternation', 3,
sub
#line 162 "etc/terminal_parser_grammar.yp"
{
                          {data => [@{$_[1]->{'data'}},$_[3][0]],type => 'alternation'};
			}
	],
	[#Rule 28
		 'simple_alternation', 3,
sub
#line 170 "etc/terminal_parser_grammar.yp"
{
                          {data => $_[2]->{'data'},
                            type => _Ends_In_Generator($_[2]->{'data'}) ? 'alternation generator' : 'alternation'};
			}
	],
	[#Rule 29
		 'equivalence_alternation', 3,
sub
#line 178 "etc/terminal_parser_grammar.yp"
{
                          {data => $_[2]->{'data'},
                            type => _Ends_In_Generator($_[2]->{'data'}) ? 'equivalence generator'
                              : 'equivalence alternation'};
			}
	],
	[#Rule 30
		 'equivalence_generator', 3,
sub
#line 187 "etc/terminal_parser_grammar.yp"
{
                          {data => $_[2][0],type => 'equivalence generator'};
			}
	],
	[#Rule 31
		 'alternation_generator', 3,
sub
#line 195 "etc/terminal_parser_grammar.yp"
{
                          {data => $_[2][0],type => 'alternation generator'};
			}
	],
	[#Rule 32
		 'alternation_value', 1, undef
	],
	[#Rule 33
		 'value', 1, undef
	],
	[#Rule 34
		 'value', 1, undef
	],
	[#Rule 35
		 'value', 1, undef
	],
	[#Rule 36
		 'value', 1, undef
	],
	[#Rule 37
		 'epilogue_opt', 0, undef
	],
	[#Rule 38
		 'epilogue_opt', 2,
sub
#line 217 "etc/terminal_parser_grammar.yp"
{
      $EPILOGUE=$_[2]
    }
	]
],
                                  @_);
    bless($self,$class);
}

#line 222 "etc/terminal_parser_grammar.yp"


sub _Error
{
  my ($value) = $_[0]->YYCurval;

  my ($what) = $$value[0] ? "input: '$$value[0]'" : "end of input";

  _SyntaxError(1, "Unexpected $what", $$value[1]);
}

#-----------------------------------------------------------------------------------------------------------------------

# Whether the last of a list of values is a generator, as in ( 0 | "#" ): a double-quoted string with a "#" that isn't
# escaped
sub _Ends_In_Generator
{
  my $values = shift;

  return $values->[-1] =~ /^"(?:.*[^\\])?#/;
}

#-----------------------------------------------------------------------------------------------------------------------

# Keep track of where bare values can be, from the tokens returned
sub _Lexer
{
  my @token = _Next_Token();

  if ($lexlevel eq 'rules')
  {
    my $type = $token[0];

    # Not the parentheses of return(NAME);
    $in_list = 1 if ($type eq '(' && $last_token ne 'RETURN') || $type eq '[';
    $in_list = 0 if $type eq ')' || $type eq ']';
    $at_pattern = ($type eq ';' || $type eq '}' || $type eq '%%') ? 1 : 0;
    $last_token = $type;
  }

  return @token;
}

#-----------------------------------------------------------------------------------------------------------------------

# A bare value, in a list or as a whole pattern, is a run of characters other than whitespace, double quotes and
# | ( ) [ ] { }. It means the same as that run in double quotes, so a "#" in it makes a generator, as in [ id_# ], and "\#" is a
# literal "#". A run that is a whole number, such as 3, -0.5 or 0x1F, stays a number. The words class and return are
# bare values, except for "class" in [ class Name ] and class Name, and int and float are bare values except in a range,
# int[1..10]. A quoted character such as 'x' stays a character.
sub _Bare_Value
{
  return if $lexlevel ne 'rules' || !($in_list || $at_pattern);

  # The class name in [ class Name ]
  return if $last_token eq 'CLASS';

  return if $$input =~ /\G(?:<<EOF>>|'(?:[^'\\]|\\.)')/;

  return if $in_list && $$input =~ /\Gclass\s+[A-Za-z_]\w*\s*\]/;
  return if $at_pattern && $$input =~ /\Gclass\s+(?!return\b)[A-Za-z_]/;

  # A numeric range, int[1..10] or float[0.0..1.0]
  return if $at_pattern && $$input =~ /\G(?:int|float)\s*\[/;

  $$input =~ /\G([^\s"|()\[\]{}]+)/gc or return;

  my $value = $1;

  return ('NUMBER', [$value, $old_lineno])
    if $value =~ /^[+-]?(?:0[xX][0-9A-Fa-f]+|(?=\d|\.\d)\d*(?:\.\d*)?(?:[Ee][+-]?\d+)?)$/;

  _SyntaxError(1, "Bare value $value ends in a backslash. Quote it", $old_lineno)
    if $value =~ /(?<!\\)(?:\\\\)*\\$/;

  my $string = "\"$value\"";

  return ($string =~ /[^\\]#/ ? 'GENERATOR_STRING' : 'STRING', [$string, $old_lineno]);
}

#-----------------------------------------------------------------------------------------------------------------------

sub _Next_Token
{

  #At EOF
  pos($$input) >= length($$input)
    and return ('', [undef, -1]);

  #In Epilogue section
  $lexlevel eq 'epilogue'
    and do
  {
    my ($pos) = pos($$input);

    $old_lineno = $lineno;
    $lineno = -1;
    pos($$input) = length($$input);
    return ('EPILOGUE', [substr($$input, $pos), $old_lineno]);
  };

  # Skip blanks. In a list, a "#" before the next | ) or ] is a generator, as in ( 0 | # ), not a comment.
  my $comment = $lexlevel eq 'rules' && $in_list ? qr/\#(?![ \t]*[|)\]])[^\n]*\n/ : qr/\#[^\n]*\n/;
  $$input =~ m{\G((?:
                            \s+           # any white space char
                        |   $comment      # Perl like comments
                        |   /\*.*?\*/     # C like comments
                        |   //[^\n]*\n    # C++ like comments
                        )+)}xsgc
    and do
  {
    my ($blanks) = $1;

    #Maybe At EOF
    pos($$input) >= length($$input)
      and return ('', [undef, -1]);

    $lineno += $blanks =~ tr/\n//;
  };

  $old_lineno = $lineno;

  $$input =~ /\G(%%)/gc
    and do
  {
    if ($lexlevel eq 'declarations')
    {
      $lexlevel = 'rules';
    }
    elsif ($lexlevel eq 'rules')
    {
      $lexlevel = 'epilogue';
    }
    return ($1, [$1, $old_lineno]);
  };

  if ($context ne 'options')
  {
    my @bare = _Bare_Value();
    return @bare if @bare;

    $$input =~ /\Greturn\b/gc
      and return ('RETURN', [undef, $old_lineno]);

    $$input =~ /\Gclass\b/gc
      and return ('CLASS', [undef, $old_lineno]);

    # A numeric range: int[1..10], int[0..100 by 5], float[0.0..1.0 by 0.1] or float[0.0..1.0]
    $$input =~ /\G(int|float)\s*\[/gc
      and do
    {
      my $kind = $1;
      my $number = qr/[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[Ee][+-]?\d+)?/;

      unless ($$input =~ /\G(\s*($number)\s*\.\.\s*($number)\s*(?:by\s+($number)\s*)?\])/gc)
      {
        _SyntaxError(2, "Malformed range. Write $kind\[start..end\] or " . "$kind\[start..end by step\]", $old_lineno);
      }

      my ($text, $start, $end, $step) = ($1, $2, $3, $4);
      $lineno += $text =~ tr/\n//;

      return ('RANGE', [_Range($kind, $start, $end, $step, $old_lineno), $old_lineno]);
    };

    $$input =~ /\G([A-Za-z_.][-A-Za-z0-9_.]*)/gc
      and return ('IDENTIFIER', [$1, $old_lineno]);

    $$input =~ /\G("(?:[^"\\]|\\\\|\\"|\\)+?")/gc
      and do
    {
      my $string = $1;
      if ($string =~ /[^\\]#/)
      {
        return ('GENERATOR_STRING', [$string, $old_lineno]);
      }
      else
      {
        return ('STRING', [$string, $old_lineno]);
      }
    };

    ($$input =~ /\G('(?:[^'\\]|\\.)')/gc)
      and do
    {
      return ('CHAR', [$1, $old_lineno]);
    };

    ($$input =~ /\G('(?:[^'\\]|\\.)')/gc)
      and do
    {
      return ('CHAR', [$1, $old_lineno]);
    };

    ($$input =~ /\G(([+-]?)(?=\d|\.\d)\d*(\.\d*)?([Ee]([+-]?\d+))?)/gc)
      and do
    {
      return ('NUMBER', [$1, $old_lineno]);
    };
  }

  $$input =~ /\G(%%)/gc
    and do
  {
    $lexlevel = 'rules';
    return ($1, [$1, $old_lineno]);
  };

=for comment
        $$input=~/\G\{/gc
    and do {
        my $code;

        my $level = 1;
        my $from=pos($$input);
        my $to;


        while($$input =~ /\G(.*?
                               (?:
                                   \#[^\n]*\n    # Perl like comments
                                 | \/\*.*?\*\/     # C like comments
                                 | \/\/[^\n]*\n    # C++ like comments
                                 | (?<!\\)'.*?(?<!\\)'  # Single-quoted strings
                                 | (?<!\\)".*?(?<!\\)"  # Double-quoted strings
                                 | ([{}]|$)         # Our match or EOF
                               )
                            )/xsgc)
        {
          if (defined $2)
          {
            if ($2 eq '}')
            {
              $level--;

              unless($level)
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
              print(2,"Unmatched { opened line $old_lineno",-1);
              last;
            }
          }
        }

        $code = substr($$input,$from,$to-$from);

        $lineno+= $code=~tr/\n//;
        return('BRACED_CODE',[ $code, $old_lineno ]);
    };
=cut

  if ($lexlevel eq 'declarations')
  {  # In declarations section
    $$input =~ /\G%option/gc
      and do
    {
      $context = 'options';
      return ('OPTION_OP', [undef, $old_lineno]);
    };
    if ($context eq 'options')
    {
      $$input =~ /\Gprefix/gc
        and do
      {
        $context = '';
        return ('OPT_PREFIX', [undef, $old_lineno]);
      };
    }

    $$input =~ /\G%\{/gc
      and do
    {
      my ($code);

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
            _SyntaxError(2, "Unmatched \%{ opened line $old_lineno", -1);
          }

          last;
        }
      }

      $code = substr($$input, $from, $to - $from);

      $lineno += $code =~ tr/\n//;
      return ('PROLOGUE', [$code, $old_lineno]);
    };

  }
  else
  {  # In rule section
  }

  $$input =~ /\G<<EOF>>/gc
    and return ('EOF_OP', [undef, $old_lineno]);

  #Always return something
  $$input =~ /\G(.)/sg
    or die "Parse::Yapp::Grammar::Parse: Match (.) failed: report as a BUG";

  $1 eq "\n"
    and ++$lineno;

  ($1, [$1, $old_lineno]);

}

#-----------------------------------------------------------------------------------------------------------------------

# Splits a decimal number as written into its sign, digits and number of decimal places, so that 1.25 is ('', '125', 2)
# and -3e2 is ('-', '300', 0)
sub _Split_Decimal
{
  my $number = shift;

  my ($sign, $whole, $fraction, $exponent) = $number =~ /^([+-]?)(\d*)(?:\.(\d*))?(?:[Ee]([+-]?\d+))?$/;

  $fraction = '' unless defined $fraction;
  $exponent = 0 unless defined $exponent;

  my $digits = $whole . $fraction;
  my $decimals = length($fraction) - $exponent;

  if ($decimals < 0)
  {
    $digits .= '0' x -$decimals;
    $decimals = 0;
  }

  return ($sign, $digits, $decimals);
}

#-----------------------------------------------------------------------------------------------------------------------

# A number as an integer count of 10^-$decimals, or undef if it is too big for a double to hold exactly
sub _Scale_Decimal
{
  my ($sign, $digits, $decimals, $scale) = @_;

  $digits .= '0' x ($scale - $decimals);
  $digits =~ s/^0+(?=\d)//;

  return undef if length($digits) > 15;

  return $sign eq '-' ? -$digits : $digits + 0;
}

#-----------------------------------------------------------------------------------------------------------------------

# The values of a range terminal. All the arithmetic is on integers counting 10^-decimals, so that values are exact:
# float[0.0..1.0 by 0.1] has 0.3 and 1.0, not 0.30000000000000004 and 0.9999999999999999. The end is a value if a whole
# number of steps reaches it. With no step, an int range counts by 1 and a float range is cut into
# $DEFAULT_FLOAT_INTERVALS equal steps, with as many decimals as they need to differ, so that float[0..1] has every
# hundredth from 0.00 to 1.00. The values are rounded if the steps don't land on those decimals, and the first and last
# are exact.
sub _Range
{
  my ($kind, $start, $end, $step, $line) = @_;

  my @parts = map { defined $_ ? [_Split_Decimal($_)] : undef } $start, $end, $step;

  my $decimals = 0;
  foreach my $part (grep { defined } @parts)
  {
    $decimals = $part->[2] if $part->[2] > $decimals;
  }

  if ($kind eq 'int' && $decimals > 0)
  {
    _SyntaxError(1, "The values of an int range must be whole numbers", $line);
    return undef;
  }

  my %range = (data => [], type => 'range', kind => $kind);

  if ($kind eq 'float' && !defined $step)
  {
    my ($start_value, $end_value);

    # Add decimals until the values differ
    while (1)
    {
      ($start_value, $end_value) =
        map { _Scale_Decimal(@$_, $decimals) } @parts[0, 1];

      last
        if !defined $start_value
        || !defined $end_value
        || abs($end_value - $start_value) >= $DEFAULT_FLOAT_INTERVALS
        || $end_value == $start_value;

      $decimals++;
    }

    unless (defined $start_value && defined $end_value)
    {
      _SyntaxError(1, "The values of this range need more than 15 digits", $line);
      return undef;
    }

    my @values;

    if ($start_value == $end_value)
    {
      @values = ($start_value);
    }
    else
    {
      use integer;

      my $span = $end_value - $start_value;
      my $intervals = $DEFAULT_FLOAT_INTERVALS;

      # Rounded to the nearest, halves away from 0
      foreach my $i (0 .. $intervals)
      {
        my $offset = (2 * abs($span) * $i + $intervals) / (2 * $intervals);
        push @values, $start_value + ($span < 0 ? -$offset : $offset);
      }
    }

    @range{'decimals', 'values', 'count'} = ($decimals, \@values, scalar @values);

    return \%range;
  }

  my ($start_value, $end_value, $step_value) =
    map { defined $_ ? _Scale_Decimal(@$_, $decimals) : 1 } @parts;

  unless (defined $start_value && defined $end_value && defined $step_value)
  {
    _SyntaxError(1, "The values of this range need more than 15 digits", $line);
    return undef;
  }

  if ($step_value == 0)
  {
    _SyntaxError(1, "The step of a range can't be 0", $line);
    return undef;
  }

  if (($end_value - $start_value) * $step_value < 0)
  {
    _SyntaxError(
      1,
      "The step of this range goes away from its end" . ($step_value > 0 ? ". Use a negative step to count down" : ''),
      $line
    );
    return undef;
  }

  my $count;
  {
    use integer;
    $count = ($end_value - $start_value) / $step_value + 1;
  }

  if ($count > 4294967295)
  {
    _SyntaxError(1, "This range has more than 4294967295 values", $line);
    return undef;
  }

  @range{'decimals', 'start', 'step', 'count'} = ($decimals, $start_value, $step_value, $count);

  return \%range;
}

#-----------------------------------------------------------------------------------------------------------------------

sub _SyntaxError
{
  my ($level, $message, $error_lineno) = @_;

  $message = "*"
    . ['Warning', 'Error', 'Fatal']->[$level]
    . "* $message, at "
    . ($error_lineno < 0 ? "eof" : "line $error_lineno") . ".\n";

  $level > 1
    and die $message;

  warn $message;

  $level > 0
    and ++$number_of_errors;

  $number_of_errors == 20
    and die "*Fatal* Too many errors detected.\n";
}

#-----------------------------------------------------------------------------------------------------------------------

sub Parse
{
  my ($self) = shift;

  @_ > 0
    or croak("No input grammar\n");

  $input = \$_[0];

  $lexlevel = 'declarations';
  $lineno = 1;
  $old_lineno = 1;
  $number_of_errors = 0;

  $token = {};
  $context = '';
  $in_list = 0;
  $at_pattern = 0;
  $last_token = '';
  %OPTIONS = ();
  %TERMINALS = ();
  @PROLOGUES = ();
  $EPILOGUE = undef;

  pos($$input) = 0;

  $self->YYParse(yylex => \&_Lexer, yyerror => \&_Error);

  $number_of_errors
    and _SyntaxError(2, "Errors detected: No output", -1);

  my %parsed;

  $parsed{'OPTIONS'} = \%OPTIONS;
  $parsed{'TERMINALS'} = \%TERMINALS;
  $parsed{'HEAD'} = \@PROLOGUES;
  $parsed{'TAIL'} = $EPILOGUE;

  return \%parsed;
}

1;

__END__

# --------------------------------------------------------------------------

=head1 NAME

yagg::TerminalParser - An internal class for the yagg parser.

=over 4

=item new()

=item Parse()

=back

=cut

1;
