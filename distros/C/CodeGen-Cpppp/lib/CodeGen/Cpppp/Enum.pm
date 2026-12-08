package CodeGen::Cpppp::Enum;

our $VERSION = '0.006'; # VERSION
# ABSTRACT: Helper for enumerations and generating related utility functions

use v5.20;
use warnings;
use Carp;
use experimental 'signatures', 'lexical_subs', 'postderef';
use Scalar::Util 'looks_like_number';
use List::Util 'any', 'min', 'max';
BEGIN { *uniqstr= List::Util->can('uniqstr') // sub { my %seen; grep !$seen{$_}++, @_ } }
use CodeGen::Cpppp::CParser;


sub new {
   # function may be called as a class method, or exported function
   my $class= !ref $_[0] && $_[0]->isa(__PACKAGE__)? shift : __PACKAGE__;
   # list of attributes, or hashref of attributes, or arrayref of values attribute
   my %attrs= @_ != 1? @_
      : ref $_[0] eq 'HASH'? %{$_[0]}
      : ref $_[0] eq 'ARRAY'? ( values => $_[0] )
      : croak "Expected attribute list, hashref of attributes, or arrayref of values";
   my $self= bless {}, $class;
   # apply num_format first because it affects set_values
   $self->num_format(delete $attrs{num_format})
      if exists $attrs{num_format};
   my @unknown= grep !$self->can($_), keys %attrs;
   croak 'Unknown attributes provided to Enum constructor: '.join(', ', sort @unknown)
      if @unknown;
   $self->$_($attrs{$_}) for keys %attrs;
   return $self;
}


sub prefix($self, @val) {
   if (@val) { $self->{prefix}= $val[0]; return $self }
   $self->{prefix} // $self->longest_common_prefix;
}

sub longest_common_prefix($self) {
   my $prefix;
   for (@{$self->{values} || []}) {
      if (!defined $prefix) {
         # everything up to the final '_'
         ($prefix)= ($_->[0] =~ /^(.*_|)/);
      }
      else {
         # remove one '_'-delimited word at a time until it matches
         while (substr($_->[0], 0, length $prefix) ne $prefix) {
            ($prefix)= ($prefix =~ /^(.*_|)./);
         }
      }
      last unless length $prefix;
   }
   return $prefix // '';
}

sub macro_prefix($self, @val) {
   if (@val) { $self->{macro_prefix}= $val[0]; return $self }
   $self->{macro_prefix} // uc($self->prefix);
}

sub symbol_prefix($self, @val) {
   if (@val) { $self->{symbol_prefix}= $val[0]; return $self }
   $self->{symbol_prefix} // lc($self->prefix);
}

sub type($self, @val) {
   if (@val) { $self->{type}= $val[0]; return $self; }
   $self->{type} // 'int';
}

sub values($self, @val) {
   return $self->set_values(@val) if @val;
   @{ $self->{values} // [] }
}

sub set_values($self, @spec) {
   my @values;
   for (@spec == 1 && ref $spec[0]? @{$spec[0]} : @spec) {
      if ('ARRAY' eq ref) {
         push @values, [ @$_ ];
      } elsif (/^\w+$/) {
         push @values, [ $_ ];
      } else {
         defined $values[-1] or croak "Got an enum value '$_' before a name";
         defined $values[-1][1] and croak "'$_' is not a valid enum name";
         $values[-1][1]= $_;
      }
   }
   # Fill in missing values with next sequential integer
   my $prev= $values[0][1] //= 0;
   for (@values[1..$#values]) {
      if (!defined $_->[1]) {
         my ($base, $ofs, $fmt)= $self->_parse_value_expr($prev);
         $_->[1]= sprintf $fmt, $ofs+1;
      }
      $prev= $_->[1];
   }
   $self->{values}= \@values;
   $self->{_analysis}= undef;
   $self;
}

sub value_table_var($self, @val) {
   if (@val) {
      $self->{value_table_var}= $val[0];
      return $self;
   }
   $self->{value_table_var} // $self->symbol_prefix . 'value_table';
}

sub indent($self, @val) {
   if (@val) {
      $self->{indent}= $val[0];
      return $self;
   }
   $self->{indent} // '   ';
}

# An indent configured on this object takes priority, followed by the indent of
# the template that is currently interpolating a value, if any.
sub _current_indent($self) {
   no warnings 'once';
   $self->{indent} // $CodeGen::Cpppp::indent // '   ';
}

sub num_format($self, @val) {
   if (@val) {
      $self->{num_format}= $val[0];
      $self->{_analysis}= undef;
      return $self;
   }
   $self->{num_format} // '%d';
}

sub max_waste_factor($self, @val) {
   if (@val) {
      $self->{max_waste_factor}= $val[0];
      $self->{_analysis}= undef;
      return $self;
   }
   $self->{max_waste_factor} // 2;
}


sub caseless($self, @val) {
   if (@val) { $self->{caseless}= $val[0]; return $self }
   $self->{caseless}
}

sub prefixless($self, @val) {
   if (@val) { $self->{prefixless}= $val[0]; return $self }
   $self->{prefixless}
}

sub lookup_by_value($self, @val) {
   if (@val) { $self->{lookup_by_value}= $val[0]; return $self }
   $self->{lookup_by_value} // 1
}

sub helper_section($self, @val) {
   if (@val) { $self->{helper_section}= $val[0]; return $self }
   $self->{helper_section}
}


our %_algorithm= map +( $_ => 1 ), qw( bsearch hashtable switch );
sub algorithm($self, @val) {
   if (@val) {
      !defined $val[0] or $_algorithm{$val[0]}
         or croak "Unknown algorithm '$val[0]', expected one of ".join(', ', sort keys %_algorithm);
      $self->{algorithm}= $val[0];
      return $self;
   }
   $self->{algorithm}
}

sub _parse_value_expr($self, $val) {
   # Make the common case fast
   return '', +$val, '%d'
      if $val =~ /^[-+]?(?:0|[1-9][0-9]*)\Z/;
   # else need to parse the expression
   my @tokens= CodeGen::Cpppp::CParser->tokenize($val);
   my $type_pattern= join '', map $_->type, @tokens;
   # Recognize patterns where a +N occurs at the end of the expression
   # Else, the whole value is the expression and will get '+N' appended.
   return $val, 0, "($val+".($self->{num_format}//'%d').")"
      unless $type_pattern =~ /(^|[-+])integer\W*$/;
   my $context= $1;
   # walk backward to last 'integer' token
   my $i= $#tokens;
   $i-- while $tokens[$i]->type ne 'integer';
   # could be start of string, -N, +N, EXPR-N, EXPR+N, or EXPR OP -N
   my $fmt_str= $val;
   my ($pos, $pos2)= ($tokens[$i]->src_pos, $tokens[$i]->src_pos+$tokens[$i]->src_len);
   my $n= $tokens[$i]->value;
   # If start of string or preceeded by '+', nothing to do.
   # If preceeded by '-', need to convert that to '+' in format string
   if ($context eq '-') {
      $n= -$n;
      $pos= $tokens[$i-1]->src_pos + 1;
      substr($fmt_str, $tokens[$i-1]->src_pos, 1, '+');
   }
   my $num_str= substr($val, $tokens[$i]->src_pos, $tokens[$i]->src_len);
   my $notation= $self->{num_format}
      // $num_str =~ /^-?0x[0-9A-F]+$/? 'X'
       : $num_str =~ /^-?0x[0-9a-f]+$/? 'x'
       : $num_str =~ /^-?0[0-9]+/? 'o'
       : 'd';
   substr($fmt_str, $pos, $pos2-$pos, '%'.($pos2-$pos).$notation);
   # The "base" is everying to the left of the number minus the number of "("
   #  to match the number of ")" to the right of the number
   my $rparen= grep $_->type eq ')', @tokens[$i..$#tokens];
   shift @tokens while $tokens[0]->type eq '(' && $rparen--;
   my $base= substr($val, $tokens[0]->src_pos, $pos-$tokens[0]->src_pos);
   return ($base, $n, $fmt_str);
}


sub is_symbolic($self) {
   $self->_analysis->{base_expr} ne '';
}

sub is_sequential($self) {
   $self->_analysis->{is_seq}
}

sub is_nearly_sequential($self) {
   $self->_analysis->{is_nearly_seq}
}

sub _analysis($self) {
   $self->{_analysis} //= do {
      my @vals= map +[ $_->[0], $self->_parse_value_expr($_->[1]) ], $self->values;
      my $base_expr= $vals[0][1];
      my %seen_ofs= ( $vals[0][2] => 1 );
      for (@vals[1..$#vals]) {
         # Can't be sequential unless they share a symbolic base expression
         $base_expr= undef, last
            unless $_->[1] eq $base_expr;
         $seen_ofs{$_->[2]}++;
      }
      my %info= (
         vals => \@vals
      );
      if (defined $base_expr) {
         # Find the min/max
         my ($min, $max)= (min(keys %seen_ofs), max(keys %seen_ofs));
         # Is it sequential?
         my ($is_seq, $is_nearly_seq, $gap);
         # don't iterate unless the range is reasonable
         if (($max - $min - @vals) <= $self->max_waste_factor * @vals) {
            $gap= 0;
            for ($min .. $max) {
               $gap++ unless $seen_ofs{$_};
            }
            $is_seq= $gap == 0;
            $is_nearly_seq= $gap <= $self->max_waste_factor * ($max-$min+1-$gap);
         }
         $info{is_seq}= $is_seq;
         $info{is_nearly_seq}= $is_nearly_seq;
         $info{gap}= $gap;
         $info{min}= $min;
         $info{max}= $max;
         $info{base_expr}= $base_expr;
      }
      \%info
   };
}


sub generate_declaration($self, %options) {
   return join "\n", $self->_generate_declaration_macros(\%options);
}

# Returns a list of [ $full_name, $short_name, $value_expr ] for each value.
# If the user specified a prefix, the names in ->values are the short names.
# Otherwise the names in ->values are the full names, and the short names are
# found by removing the longest common prefix.
sub _names($self) {
   my @vals= $self->values;
   if (defined $self->{prefix} || defined $self->{macro_prefix}) {
      my $prefix= $self->macro_prefix;
      return map [ $prefix.$_->[0], $_->[0], $_->[1] ], @vals;
   } else {
      my $n= length $self->longest_common_prefix;
      return map [ $_->[0], substr($_->[0], $n), $_->[1] ], @vals;
   }
}

# Returns the same as _names, with a 4th element of the index within ->values,
# but in the order of the rows of the value table.  The table is in order of
# declaration, except for algorithm 'bsearch' where it is in order of name.
sub _rows($self) {
   my $i= 0;
   my @rows= map [ @$_, $i++ ], $self->_names;
   @rows= sort { $a->[0] cmp $b->[0] or $a->[3] <=> $b->[3] } @rows
      if $self->_algorithm eq 'bsearch';
   @rows;
}

sub _generate_declaration_macros($self, $options) {
   my @names= $self->_names;
   my $name_width= max map length($_->[0]), @names;
   return map sprintf("#define %-${name_width}s %s", $_->[0], $_->[2]), @names;
}


sub generate_static_tables($self, %options) {
   my @code= $self->_generate_enum_table(\%options);
   my $alg= $self->_algorithm;
   push @code, $self->_generate_bsearch_tables(\%options) if $alg eq 'bsearch';
   push @code, $self->_generate_hash_tables(\%options) if $alg eq 'hashtable';
   return join "\n", @code;
}

# The algorithm is deliberately not an option of the generate_ methods because
# they all need to agree on the order of the table.
sub _algorithm($self) {
   my $alg= $self->algorithm // 'switch';
   croak "Unknown algorithm '$alg'" unless $_algorithm{$alg};
   $alg;
}

sub _generate_enum_table($self, $options) {
   my @names= map $_->[0], $self->_rows;
   my $name_width= max map length, @names;
   my $indent= $self->_current_indent;
   my $fmt= $indent.$indent.'{ "%s",%*s %s },';
   my @code= (
      "const struct { const char *name; const ".$self->type." value; }",
      $indent . $self->value_table_var . "[] = {",
      (map sprintf($fmt, $_, $name_width-length, '', $_), @names),
      $indent . '};'
   );
   substr($code[-2], -1, 1, ''); # remove trailing comma
   return @code;
}


sub generate_lookup_by_value($self, %options) {
   croak "Lookup by value is disabled by attribute 'lookup_by_value'"
      unless $self->lookup_by_value;
   return join "\n", $self->_algorithm eq 'bsearch'
      ? $self->_generate_lookup_by_value_bsearch(\%options)
      : $self->_generate_lookup_by_value_switch(\%options);
}

sub _generate_lookup_by_value_switch($self, $options) {
   my @rows= $self->_rows;
   my $name_width= max map length($_->[0]), @rows;
   my $val_variable= 'value';
   my $enum_table= $self->value_table_var;
   # Generate a switch() table to look them up
   my @code= "switch ($val_variable) {";
   my $fmt=  "case %s:%*s return ${enum_table}[%d].name;";
   # A value can only appear in the switch once.  When several names share a
   # value, the first name declared is the one returned.
   my %seen;
   for (sort { $rows[$a][3] <=> $rows[$b][3] } 0..$#rows) {
      next if $seen{$rows[$_][2]}++;
      push @code, sprintf($fmt, $rows[$_][0], $name_width - length($rows[$_][0]), '', $_);
   }
   push @code, 'default: return NULL;', '}';
   return @code;
}


sub generate_lookup_by_name($self, %options) {
   my $method= $self->can("_generate_lookup_by_name_".$self->_algorithm);
   my @code= $self->$method(\%options);
   push @code, 'return '.($options{idx_var} // 'test_el').' >= 0;'
      if $options{return} // 1;
   return join "\n", @code;
}

# Collect everything the name-lookup generators need to know about the names
# and the options that affect how they are compared.
sub _name_search_info($self, $options) {
   my @names= $self->_rows;
   my %info= (
      names => \@names,
      caseless => $options->{caseless} // $self->caseless,
      prefixless => $options->{prefixless} // $self->prefixless,
   );
   # For caseless matching, the input gets copied to a buffer in a single case
   # so that each character is only converted once.  If the names of the enum
   # are entirely one case, convert to that so the buffer can be compared
   # directly to the name.  Else convert to lowercase and also convert each
   # character of the name.  The conversion only applies to ASCII letters, so
   # that the code generated here doesn't depend on the locale at runtime.
   if ($info{caseless}) {
      my $all_names= join '', map $_->[0], @names;
      # Convert to whichever case is most common in the names, so that the
      # final comparison usually finds the characters equal without needing
      # to convert the name.
      if (($all_names =~ tr/A-Z//) >= ($all_names =~ tr/a-z//)) {
         @info{qw( norm c_norm c_differs names_are_normalized )}=
            (sub { $_[0] =~ tr/a-z/A-Z/r }, \&_c_ascii_upper, \&_c_differs_from_upper,
             $all_names !~ /[a-z]/);
      } else {
         @info{qw( norm c_norm c_differs names_are_normalized )}=
            (sub { $_[0] =~ tr/A-Z/a-z/r }, \&_c_ascii_lower, \&_c_differs_from_lower,
             $all_names !~ /[A-Z]/);
      }
   }
   my $norm= $info{norm};
   # Each element of the search set is [ $string, $table_idx, $offset_within_table_name ]
   my (@search_set, %seen);
   for (0..$#names) {
      push @search_set, [ $names[$_][0], $_, 0 ];
   }
   if ($info{prefixless}) {
      for (0..$#names) {
         my $ofs= length($names[$_][0]) - length($names[$_][1]);
         push @search_set, [ $names[$_][1], $_, $ofs ]
            if $ofs && length $names[$_][1];
      }
   }
   # A string can only resolve to one element.  If two strings are the same
   # (after ignoring case or prefix) then that is only allowed if they are
   # aliases for the same value, and then the first one wins.
   @search_set= grep {
      my $prev= $seen{$norm? $norm->($_->[0]) : $_->[0]} //= $_;
      croak "Name '$_->[0]' (for $names[$_->[1]][0]) is ambiguous with '$prev->[0]'"
         . " (for $names[$prev->[1]][0]), and they have different values"
         if $names[$prev->[1]][2] ne $names[$_->[1]][2];
      $prev == $_
   } @search_set;
   $info{search_set}= \@search_set;
   $info{longest}= max map length($_->[0]), @search_set;
   # All names share the prefix, so there is only one possible nonzero offset
   ($info{prefix_len})= map $_->[2], grep $_->[2], @search_set;
   \%info;
}

# C expressions which convert a char to upper or lower case by the ASCII rules,
# regardless of locale.
sub _c_ascii_upper($c) { "((unsigned char)($c - 'a') < 26? $c - 32 : $c)" }
sub _c_ascii_lower($c) { "((unsigned char)($c - 'A') < 26? $c + 32 : $c)" }
# C expressions which are true if char $c, already converted to upper (or lower)
# case, is not the same letter as char $n.  Equal characters are the usual case
# and are tested first.
sub _c_differs_from_upper($c, $n) { "$c != $n && ($c != $n - 32 || (unsigned char)($n - 'a') >= 26)" }
sub _c_differs_from_lower($c, $n) { "$c != $n && ($c != $n + 32 || (unsigned char)($n - 'A') >= 26)" }

sub _generate_lookup_by_name_switch($self, $options) {
   my $info= $self->_name_search_info($options);
   my $caseless= $info->{caseless};
   my $indent= $self->_current_indent;
   my $len_var= $options->{len_var} // 'len';
   my $str_ptr= $options->{str_ptr} // 'str';
   my $enum_table= $self->value_table_var;
   my $idx_var= $options->{idx_var} // 'test_el';
   my ($ofs_var, $pos_var, $buf_var, $ch_var)= map $idx_var.$_, qw( _ofs _pos _buf _ch );
   my ($norm, $c_norm, $names_are_normalized)= @{$info}{qw( norm c_norm names_are_normalized )};
   my $value_var= $options->{value_var};
   my @search_set= @{ $info->{search_set} };
   my $have_ofs= defined $info->{prefix_len};
   my %by_len;
   for (@search_set) {
      push @{ $by_len{length $_->[0]} }, $_;
   }
   my @lengths= sort { $a <=> $b } keys %by_len;
   my @code= (
      "int $idx_var= 0".($have_ofs? ", $ofs_var= 0" : '').";",
      ($caseless? (
         "char ${buf_var}[$lengths[-1]];",
         "size_t $pos_var;",
         "for ($pos_var= 0; $pos_var < $len_var && $pos_var < $lengths[-1]; $pos_var++)",
         "${indent}${buf_var}[$pos_var]= ".$c_norm->("${str_ptr}[$pos_var]").";",
      ) : ()),
      "switch ($len_var) {",
   );
   # Generate one binary decision tree for each string length.  Each 'case' is
   # a block which is followed by 'if (0)' so that when the block finishes,
   # execution skips over the remaining 'case' blocks and lands on the string
   # comparison which follows the last one.
   for (@lengths) {
      my @split_expr= $self->_binary_split($by_len{$_}, $norm, $caseless? $buf_var : $str_ptr, $idx_var);
      push @code,
         "case $_: {",
         (map "$indent$_", @split_expr),
         ($_ == $lengths[-1]? "}" : "} if (0)");
   }
   # The decision tree only chose the one element which could match.
   # Now verify the whole string.  The 'else' of that comparison is the same
   # code as an unknown length.  The length of the name in the table is already
   # known to equal the length of the string, so the comparison never needs to
   # read the byte following the string, and the string does not need to be
   # NUL-terminated.
   my $name_expr= "${enum_table}[$idx_var].name".($have_ofs? " + $ofs_var" : '');
   push @code, !$caseless? (
      "${indent}if (memcmp($str_ptr, $name_expr, $len_var) == 0) {",
   ) : $names_are_normalized? (
      "${indent}if (memcmp($buf_var, $name_expr, $len_var) == 0) {",
   ) : (
      # There isn't a portable caseless comparison function, so use a loop.
      "${indent}for ($pos_var= 0; $pos_var < $len_var; $pos_var++) {",
      "${indent}${indent}char $ch_var= (${name_expr})[$pos_var];",
      "${indent}${indent}if (".$info->{c_differs}->("${buf_var}[$pos_var]", $ch_var).") break;",
      "${indent}}",
      "${indent}if ($pos_var == $len_var) {",
   );
   push @code,
      (defined $value_var
         ? "${indent}${indent}$value_var= ${enum_table}[$idx_var].value;"
         : "${indent}${indent}if (value_out) *value_out= ${enum_table}[$idx_var].value;"
      ),
      "${indent}} else",
      "default:",
      "${indent}$idx_var= -1;",
      "}";
   return @code;
}

# $vals is a list of [ $string, $table_idx, $offset ] all having the same length
# of string.  $norm is an optional coderef that normalizes the case of a string,
# when the characters of $str_var have been normalized the same way.
sub _binary_split($self, $vals, $norm, $str_var, $idx_var='test_el') {
   # Stop at length 1
   return "$idx_var= $vals->[0][1];".($vals->[0][2]? " ${idx_var}_ofs= $vals->[0][2];" : '')
      if @$vals == 1;
   # Find a character comparison that splits the list roughly in half.
   my $goal= .5 * scalar @$vals;
   # Test every possible character and keep track of the best.
   my ($best_i, $best_ch, $best_less);
   for (my $i= 0; $i < length $vals->[0][0]; ++$i) {
      my @chars= map substr($_->[0], $i, 1), @$vals;
      @chars= map $norm->($_), @chars if $norm;
      for my $ch (uniqstr @chars) {
         my @less= map $vals->[$_], grep $chars[$_] lt $ch, 0..$#chars;
         ($best_i, $best_ch, $best_less)= ($i, $ch, \@less)
            if !defined $best_i || abs($goal - @less) < abs($goal - @$best_less);
      }
   }
   # Binary split the things less than the pivot character
   my @less_src= $self->_binary_split($best_less, $norm, $str_var, $idx_var);
   # Binary split the things greater-or-equal to the pivot character
   my %less= map +($_->[0] => 1), @$best_less;
   my @ge_src= $self->_binary_split([ grep !$less{$_->[0]}, @$vals ], $norm, $str_var, $idx_var);
   my $indent= $self->_current_indent;
   return (
      "if (${str_var}[$best_i] < '$best_ch') {",
      (map $indent.$_, @less_src),
      (@ge_src > 1
         # combine "else { if"
         ? ( '} else '.$ge_src[0], @ge_src[1..$#ge_src] )
         # else { statement }
         : ( '} else {', (map $indent.$_, @ge_src), '}' )
      )
   );
}

# ---------------------------------------------------------------------------
# Algorithm 'bsearch'
#
# The value table is written in order of name, and the lookups are calls to
# one function shared by every enum.  For orderings that differ from the
# table, an array of row numbers is generated in that order.

our $find_fn= 'cpppp_enum_find';
our $find_fn_proto= <<'END_C';
int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type)
END_C
chomp $find_fn_proto;
our @find_fn_includes= ( '#include <stddef.h>', '#include <string.h>' );
our $find_fn_doc= <<'END_C';
/* Binary search of a table of 'count' structs of size 'stride', for the one
 * whose field at 'key_ofs' matches the 'key_len' bytes at 'key'.
 * 'order' lists the rows of the table in the order being searched, or is NULL
 * if the table itself is in that order.
 * The low byte of key_type describes the field:
 *   0: pointer to a NUL-terminated name
 *   1: same, compared ignoring the case of ASCII letters
 *   2: signed integer of size key_len
 *   3: unsigned integer of size key_len
 * The remaining bits of key_type (key_type >> 8) are a number of bytes to
 * skip at the start of each name.
 * Returns the row number, or -1 if not found.
 */
END_C
our $find_fn_body= <<'END_C';
{
   size_t lo= 0, hi= count, mid, row, pos, skip= (size_t) key_type >> 8;
   const char *rec, *name, *str= (const char *) key;
   int cmp, type= key_type & 0xFF;
   #define CPPPP_ENUM_CMP(T) { T a, b; memcpy(&a, key, sizeof a); \
      memcpy(&b, rec, sizeof b); cmp= a < b? -1 : a > b; }
   #define CPPPP_ENUM_UPPER(c) ((c) >= 'a' && (c) <= 'z'? (c) - 32 : (c))
   while (lo < hi) {
      mid= (lo + hi) / 2;
      row= order? order[mid] : mid;
      rec= (const char *) table + row * stride + key_ofs;
      if (type == 2) {
         if (key_len == sizeof(signed char)) CPPPP_ENUM_CMP(signed char)
         else if (key_len == sizeof(short)) CPPPP_ENUM_CMP(short)
         else if (key_len == sizeof(int)) CPPPP_ENUM_CMP(int)
         else if (key_len == sizeof(long)) CPPPP_ENUM_CMP(long)
         else CPPPP_ENUM_CMP(long long)
      } else if (type == 3) {
         if (key_len == sizeof(unsigned char)) CPPPP_ENUM_CMP(unsigned char)
         else if (key_len == sizeof(unsigned short)) CPPPP_ENUM_CMP(unsigned short)
         else if (key_len == sizeof(unsigned)) CPPPP_ENUM_CMP(unsigned)
         else if (key_len == sizeof(unsigned long)) CPPPP_ENUM_CMP(unsigned long)
         else CPPPP_ENUM_CMP(unsigned long long)
      } else {
         name= *(const char * const *) rec + skip;
         for (pos= 0, cmp= 0; !cmp && pos < key_len; pos++)
            cmp= !name[pos]? 1
               : type? CPPPP_ENUM_UPPER((unsigned char) str[pos]) - CPPPP_ENUM_UPPER((unsigned char) name[pos])
               : (unsigned char) str[pos] - (unsigned char) name[pos];
         if (!cmp && name[key_len])
            cmp= -1;
      }
      if (cmp < 0)
         hi= mid;
      else if (cmp > 0)
         lo= mid + 1;
      else
         return (int) row;
   }
   #undef CPPPP_ENUM_CMP
   #undef CPPPP_ENUM_UPPER
   return -1;
}
END_C

# The key_type of the shared function for a C integer type, or undef if the
# type isn't known to be an integer of known signedness.
sub _find_fn_int_type($type) {
   $type =~ s/^\s+|\s+$//g;
   $type =~ s/\s+/ /g;
   return 3 if $type =~ /^(?:unsigned(?: (?:char|short|int|long|long long))?(?: int)?|uint(?:8|16|32|64)_t|size_t)$/;
   return 2 if $type =~ /^(?:(?:signed )?(?:short|int|long|long long)(?: int)?|signed(?: char)?|int(?:8|16|32|64)_t|ssize_t)$/;
   return undef;
}

# The shared function is always compared in upper case, to match the common
# convention for enum names so that they seldom need a second ordering.
sub _bsearch_norm { $_[0] =~ tr/a-z/A-Z/r }

# Row numbers in order of the name, as it will be compared.
sub _name_order($self, $caseless=0) {
   my @keys= map +($caseless? _bsearch_norm($_->[0]) : $_->[0]), $self->_rows;
   [ sort { $keys[$a] cmp $keys[$b] or $a <=> $b } 0..$#keys ]
}

# Row numbers in order of value, with one element per distinct value (the
# first one declared).  Returns undef if the order of the values can't be
# determined, which is when they are expressions that don't share a common
# base expression.
sub _value_order($self) {
   my $info= $self->_analysis;
   return undef unless defined $info->{base_expr};
   my @rows= $self->_rows;
   my @ofs= map $info->{vals}[$_->[3]][2], @rows;
   my %seen;
   [ sort { $ofs[$a] <=> $ofs[$b] }
     grep !$seen{$ofs[$_]}++,
     sort { $rows[$a][3] <=> $rows[$b][3] } 0..$#rows ]
}

# True if the order is the same as the first N rows of the table
sub _is_identity($order) {
   !grep $order->[$_] != $_, 0..$#$order
}

# C expression for the 'order' argument
sub _order_arg($self, $order, $var) {
   _is_identity($order)? q{NULL} : $var;
}

sub _by_name_caseless_var($self) { $self->symbol_prefix . 'by_name_caseless' }
sub _by_value_var($self)         { $self->symbol_prefix . 'by_value' }

sub _generate_index_table($self, $name, $order) {
   my $indent= $self->_current_indent;
   my @code= "const unsigned short ${name}[] = {";
   my $line= $indent;
   for (0..$#$order) {
      my $item= $order->[$_] . ($_ < $#$order? ',' : '');
      if (length($line) + 1 + length($item) > 78 && $line =~ /\S/) {
         push @code, $line;
         $line= $indent;
      }
      $line .= ($line =~ /\S/? ' ' : '') . $item;
   }
   push @code, $line, '};';
   return @code;
}

sub _generate_bsearch_tables($self, $options) {
   my $count= scalar $self->values;
   croak "Algorithm 'bsearch' is limited to 65536 values"
      if $count > 0x10000;
   my @code;
   # Caseless comparison can be a different order than the table
   if ($options->{caseless} // $self->caseless) {
      my $order= $self->_name_order(1);
      push @code, $self->_generate_index_table($self->_by_name_caseless_var, $order)
         unless _is_identity($order);
   }
   my $order= $self->_value_order;
   push @code, $self->_generate_index_table($self->_by_value_var, $order)
      if $order && $self->lookup_by_value && !_is_identity($order);
   push @code, $self->_generate_find_function($options);
   return @code;
}

# Either a static definition of the shared function, or an extern declaration
# with the definition written (once) to the helper section.
sub _generate_find_function($self, $options) {
   $self->_generate_helper_function($options, {
      name => $find_fn, proto => $find_fn_proto, doc => $find_fn_doc,
      body => $find_fn_body, includes => \@find_fn_includes,
   });
}

sub _generate_helper_function($self, $options, $fn) {
   my ($find_fn, $find_fn_proto, $find_fn_doc, $find_fn_body, @find_fn_includes)
      = (@{$fn}{qw( name proto doc body )}, @{$fn->{includes}});
   my $guard= uc $find_fn;
   my @body= split /\n/, $find_fn_body;
   # use the indent of the surrounding code
   my $indent= $self->_current_indent;
   s/^((?:   )+)/$indent x (length($1)\/3)/e for @body;
   my @static_def= (
      "#ifndef $guard",
      "#define $guard",
      @find_fn_includes,
      (split /\n/, $find_fn_doc),
      (split /\n/, "static $find_fn_proto"),
      @body,
      "#endif",
   );
   my $output= $options->{output};
   if (!defined $output) {
      no warnings 'once';
      my $tpl= $CodeGen::Cpppp::Template::current_template;
      $output= $tpl->{output} if $tpl;
   }
   # If the section wasn't specified (which is different from specifying undef)
   # then use private_decl when there is an Output object to write it to.
   my $section= exists $options->{helper_section}? $options->{helper_section}
      : exists $self->{helper_section}? $self->{helper_section}
      : defined $output && $output->has_section('private_decl')? 'private_decl'
      : undef;
   return @static_def
      unless defined $section && length $section;
   defined $output
      or croak "Option 'helper_section' requires being called from a template,"
         . " or the 'output' option";
   $output->has_section($section)
      or croak "No defined output section '$section'";
   # TODO: this record of what was written belongs in $output->section_meta,
   # once the design of that metadata is settled.
   my $first= !$output->{emitted_helper}{$section}{$find_fn}++;
   # The private declarations get a static definition, which is still guarded
   # in case some other source of code adds the same function.
   if ($section eq 'private_decl') {
      $output->append($section, join("\n", @static_def)."\n")
         if $first;
      return;
   }
   # Any other section gets one external definition, and each user of it
   # needs a declaration.
   $output->append($section, join("\n",
         @find_fn_includes,
         (split /\n/, $find_fn_doc),
         $find_fn_proto,
         @body,
      )."\n")
      if $first;
   return (
      "#ifndef $guard",
      "#define $guard",
      $find_fn_includes[0],
      (split /\n/, "extern $find_fn_proto;"),
      "#endif",
   );
}

sub _generate_lookup_by_value_bsearch($self, $options) {
   my $order= $self->_value_order
      # can't sort unknown expressions, but the C compiler can make a switch.
      or return $self->_generate_lookup_by_value_switch($options);
   my $indent= $self->_current_indent;
   my $enum_table= $self->value_table_var;
   my $order_arg= $self->_order_arg($order, $self->_by_value_var);
   # The shared function can only read integer types of known signedness
   if (my $key_type= _find_fn_int_type($self->type)) {
      return (
         "int row= $find_fn($enum_table, sizeof ${enum_table}[0], ".scalar(@$order).", $order_arg,",
         "${indent}(const char *) &${enum_table}[0].value - (const char *) &${enum_table}[0],",
         "${indent}&value, sizeof value, $key_type /* ".($key_type == 3? "unsigned" : "signed")." integer */);",
         "return row < 0? NULL : ${enum_table}[row].name;",
      );
   }
   my $row= $order_arg eq 'NULL'? 'mid' : $self->_by_value_var.'[mid]';
   return (
      "size_t lo= 0, hi= ".scalar(@$order).", mid;",
      "while (lo < hi) {",
      "${indent}mid= (lo + hi) / 2;",
      "${indent}if (value < ${enum_table}[$row].value)",
      "${indent}${indent}hi= mid;",
      "${indent}else if (value > ${enum_table}[$row].value)",
      "${indent}${indent}lo= mid + 1;",
      "${indent}else",
      "${indent}${indent}return ${enum_table}[$row].name;",
      "}",
      "return NULL;",
   );
}

sub _generate_lookup_by_name_bsearch($self, $options) {
   # this also checks for ambiguous names
   my $info= $self->_name_search_info($options);
   my $caseless= $info->{caseless}? 1 : 0;
   my $indent= $self->_current_indent;
   my $len_var= $options->{len_var} // 'len';
   my $str_ptr= $options->{str_ptr} // 'str';
   my $enum_table= $self->value_table_var;
   my $idx_var= $options->{idx_var} // 'test_el';
   my $value_var= $options->{value_var};
   my $count= scalar @{$info->{names}};
   my $order_arg= !$caseless? 'NULL'
      : $self->_order_arg($self->_name_order(1), $self->_by_name_caseless_var);
   my sub call($skip) {
      my $key_type= $skip? "($skip << 8) | $caseless" : $caseless;
      my $comment= ($skip? "name after prefix" : "name") . ($caseless? ", ignoring case" : "");
      "$find_fn($enum_table, sizeof ${enum_table}[0], $count, $order_arg, "
      . "0, $str_ptr, $len_var, $key_type /* $comment */);"
   }
   return (
      "int $idx_var= ".call(0),
      # For prefixless matching, search the complete names first, and then
      # search again comparing to the portion of the name after the prefix.
      # All names have the same prefix, so that is the same order.
      ($info->{prefix_len}? (
         "if ($idx_var < 0)",
         "${indent}$idx_var= ".call($info->{prefix_len}),
      ) : ()),
      (defined $value_var
         ? "if ($idx_var >= 0) $value_var= ${enum_table}[$idx_var].value;"
         : "if ($idx_var >= 0 && value_out) *value_out= ${enum_table}[$idx_var].value;"
      ),
   );
}

# ---------------------------------------------------------------------------
# Algorithm 'hashtable'
#
# A perfect hash of the names, built with the "hash and displace" method
# (Rasmus Pagh, "Hash and Displace: Efficient Evaluation of Minimal Perfect
# Hash Functions", 1999; refined as "CHD" by Belazzougui, Botelho and
# Dietzfelbinger, "Hash, Displace, and Compress", 2009).  The names are divided
# into small buckets by some bits of their hash, and each bucket is assigned a
# displacement which, added to other bits of the hash, puts each of its names
# into a slot of the table that no other name uses.  A lookup then inspects
# exactly one slot.
#
# The hash of a string is the usual multiplicative one, h= h * MUL + c (it is
# Daniel J. Bernstein's "djb2" when MUL is 33) where the multiplier is a
# parameter of the table so that a different one can be chosen if two names
# happen to collide.  The result is mixed with the 32-bit finalizer of
# MurmurHash3 by Austin Appleby, which is in the public domain.

our $hash_fn= 'cpppp_enum_hash_find';
our $hash_fn_proto= <<'END_C';
int cpppp_enum_hash_find(const void *table, size_t stride, size_t count,
      const unsigned short *hash, const char *str, size_t len, int key_type)
END_C
chomp $hash_fn_proto;
our @hash_fn_includes= ( '#include <stddef.h>', '#include <stdint.h>' );
our $hash_fn_doc= <<'END_C';
/* Find the 'len' bytes at 'str' among the names of a table of 'count' structs
 * of size 'stride' whose first field is a pointer to a NUL-terminated name,
 * using a perfect hash table generated for those names.
 * 'hash' is: multiplier, bucket mask, slot mask, displacement of each bucket,
 * and then the slots.  A slot is a row number, or a row number plus 'count'
 * if the string is that row's name without its prefix, or larger if empty.
 * The low byte of key_type is 1 to ignore the case of ASCII letters, and the
 * remaining bits (key_type >> 8) are the length of the prefix.
 * The hash is h * multiplier + c for each character (as in D. J. Bernstein's
 * "djb2") finished with the mixing function of A. Appleby's MurmurHash3, and
 * the table is built by the "hash and displace" method of R. Pagh.
 * Returns the row number, or -1 if not found.
 */
END_C
our $hash_fn_body= <<'END_C';
{
   size_t pos, row, skip= 0;
   const char *name;
   int fold= key_type & 0xFF;
   unsigned c, n;
   uint32_t h= (uint32_t) len;
   #define CPPPP_ENUM_UPPER(c) ((c) - 'a' < 26u? (c) - 32 : (c))
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      h= h * hash[0] + (fold? CPPPP_ENUM_UPPER(c) : c);
   }
   h ^= h >> 16;
   h *= 0x85EBCA6BU;
   h ^= h >> 13;
   h *= 0xC2B2AE35U;
   h ^= h >> 16;
   row= hash[4 + hash[1] + (((h >> 16) + hash[3 + (h & hash[1])]) & hash[2])];
   if (row >= count) {
      row -= count;
      skip= (size_t) key_type >> 8;
      if (row >= count)
         return -1;
   }
   name= *(const char * const *)((const char *) table + row * stride) + skip;
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      n= (unsigned char) name[pos];
      if (!n || (c != n && (!fold || CPPPP_ENUM_UPPER(c) != CPPPP_ENUM_UPPER(n))))
         return -1;
   }
   #undef CPPPP_ENUM_UPPER
   return name[len]? -1 : (int) row;
}
END_C

# 32-bit multiplication that doesn't depend on perl's integer size
sub _mul32($a, $b) {
   ((($a * ($b >> 16)) % 65536) * 65536 + $a * ($b & 0xFFFF)) % 4294967296;
}

# This must match the C function above
sub _hash32($str, $mul) {
   my $h= length $str;
   $h= ($h * $mul + $_) % 4294967296 for unpack 'C*', $str;
   $h ^= $h >> 16;
   $h= _mul32($h, 0x85EBCA6B);
   $h ^= $h >> 13;
   $h= _mul32($h, 0xC2B2AE35);
   $h ^= $h >> 16;
   return $h;
}

# Multipliers to try, in order.  The first seldom fails.
our @hash_multipliers= ( 33, 257, 31, 131, 65599 % 65536, map 2*$_+1001, 0..50 );

# Build the perfect hash for a list of [ $string, $slot_value ].
# Returns an arrayref of the 'hash' array described in the C comment, or
# undef if one could not be found.
sub _build_perfect_hash($keys, $empty) {
   my $n= @$keys;
   my ($slot_count, $bucket_count)= (1, 1);
   # Leave a quarter of the slots empty, unless that exceeds what a 16-bit
   # mask can describe.
   $slot_count <<= 1 while $slot_count < $n + ($n >> 2) && $slot_count < 0x10000;
   return undef if $n > $slot_count;
   $bucket_count <<= 1 while $bucket_count * 4 < $n;
   for (; $slot_count <= 0x10000; $slot_count <<= 1) {
      mul: for my $mul (@hash_multipliers) {
         my (@buckets, %seen);
         for (@$keys) {
            my $h= _hash32($_->[0], $mul);
            next mul if $seen{$h}++;
            push @{ $buckets[$h & ($bucket_count-1)] }, [ $h >> 16, $_->[1] ];
         }
         my @slots= ($empty) x $slot_count;
         my @displace= (0) x $bucket_count;
         # Largest buckets first, while there is the most room
         for my $b (sort { @{$buckets[$b]} <=> @{$buckets[$a]} or $a <=> $b }
                    grep $buckets[$_], 0..$#buckets
         ) {
            my $found;
            d: for my $d (0 .. $slot_count-1) {
               my %used;
               for (@{ $buckets[$b] }) {
                  my $slot= ($_->[0] + $d) & ($slot_count-1);
                  next d if $slots[$slot] != $empty || $used{$slot}++;
               }
               $slots[ ($_->[0] + $d) & ($slot_count-1) ]= $_->[1]
                  for @{ $buckets[$b] };
               $displace[$b]= $d;
               $found= 1;
               last;
            }
            next mul unless $found;
         }
         return [ $mul, $bucket_count-1, $slot_count-1, @displace, @slots ];
      }
   }
   return undef;
}

sub _hash_var($self, $info) {
   $self->symbol_prefix . 'name_hash'
      . ($info->{caseless}? '_caseless' : '')
      . ($info->{prefix_len}? '_prefixless' : '');
}

sub _generate_hash_tables($self, $options) {
   # this also checks for ambiguous names
   my $info= $self->_name_search_info($options);
   my $count= scalar @{$info->{names}};
   croak "Algorithm 'hashtable' is limited to 32767 values"
      if $count > 0x7FFF;
   my @keys= map [
         ($info->{caseless}? _bsearch_norm($_->[0]) : $_->[0]),
         $_->[1] + ($_->[2]? $count : 0)
      ], @{$info->{search_set}};
   my $hash= _build_perfect_hash(\@keys, 2 * $count)
      or croak "Can't find a perfect hash for the names of this enum";
   return (
      $self->_generate_index_table($self->_hash_var($info), $hash),
      $self->_generate_helper_function($options, {
         name => $hash_fn, proto => $hash_fn_proto, doc => $hash_fn_doc,
         body => $hash_fn_body, includes => \@hash_fn_includes,
      }),
   );
}

sub _generate_lookup_by_name_hashtable($self, $options) {
   my $info= $self->_name_search_info($options);
   my $caseless= $info->{caseless}? 1 : 0;
   my $len_var= $options->{len_var} // 'len';
   my $str_ptr= $options->{str_ptr} // 'str';
   my $enum_table= $self->value_table_var;
   my $idx_var= $options->{idx_var} // 'test_el';
   my $value_var= $options->{value_var};
   my $count= scalar @{$info->{names}};
   my $skip= $info->{prefix_len};
   my $key_type= $skip? "($skip << 8) | $caseless" : $caseless;
   my $comment= ($skip? "name with or without prefix" : "name") . ($caseless? ", ignoring case" : "");
   return (
      "int $idx_var= $hash_fn($enum_table, sizeof ${enum_table}[0], $count, "
         . $self->_hash_var($info) . ", $str_ptr, $len_var, $key_type /* $comment */);",
      (defined $value_var
         ? "if ($idx_var >= 0) $value_var= ${enum_table}[$idx_var].value;"
         : "if ($idx_var >= 0 && value_out) *value_out= ${enum_table}[$idx_var].value;"
      ),
   );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

CodeGen::Cpppp::Enum - Helper for enumerations and generating related utility functions

=head1 SYNOPSIS

  ## my $enum= CodeGen::Cpppp::Enum->new(
  ##   prefix => 'MYENUM_', type => 'int', values => q(
  ##     VAL_1      1
  ##     VAL_2
  ##     ALT_VAL
  ##     SOME_VAL
  ##     OTHER_VAL  1<<10
  ##     NONE       -1
  ## ));
  ## section PUBLIC;
  
  ${{ $enum->generate_declaration }}
  
  extern const char * myenum_name(int value);
  extern bool myenum_parse(const char *str, size_t len, int *value_out);
  
  ## section PRIVATE;

  ${{ $enum->generate_static_tables }}

  const char * myenum_name(int value) {
    ${{ $enum->generate_lookup_by_value }}
  }
  
  bool myenum_parse(const char *str, size_t len, int *value_out) {
    ${{ $enum->generate_lookup_by_name }}
  }

=head1 DESCRIPTION

This utility module helps you generate C code for enumerations.

First, you create an instance of this object and load it with a list of enum
values.  These can come from a supplied list, or you can parse a header to find
them.  This module supports multiple names with the same value, but not
multiple values with the same name.

Next, you can generate the definition of the enum as either C<#define> macros or
a C++ C<< enum { ... } >> syntax.

This also can generate code that looks up the name by the value, or parses a
name to get the value.  The header would generally look like:

  #define EXAMPLE_1 1
  #define EXAMPLE_2 2
  
  // Returns true if found a match
  extern bool example_parse(const char *ch, int len, int *value_out);
  extern const char *example_name(int enum_val);

There are several implementations to choose from, and a sensible one will be
chosen by default based on the patterns in your enum values.

=head1 CONSTRUCTOR

=head2 new

Standard constructor.  Pass values for any of the non-readonly attributes below.

=head1 ATTRIBUTES

=head2 prefix

String to be prefixed onto each name of the enum.  You may then optionally
allow name lookups that match strings without the prefix as well as ones that
include it.
If you do not set this attribute, it defaults to L</longest_common_prefix>.

=head2 longest_common_prefix

Compares all the names in L</values>, splitting them on "_", looking for the
longest prefix shared by all of them.  This either returns a string ending with
"_", or an empty string.

  enum([qw( A_B_1 A_B_2 A_B_4 )])->longest_common_prefix;  # "A_B_"
  enum([qw( A_B_1 A_C_2       )])->longest_common_prefix;  # "A_"
  enum([qw( A_B_1 B_C_2       )])->longest_common_prefix;  # ""

=head2 type

Defaults to 'int'.

=head2 values

Returns a list of C<< [ $name, $value ] >>.  You can initialize it with a list
or arrayref containing C<$name> or C<< [ $name, $value ] >>.  Any element
without a value will get the next sequential value from the previous entry,
starting from 0.

=head2 value_table_var

C Variable name of the constant which holds the official list of enum values.

=head2 indent

Set to a literal string to use for each level of indent in generated code.

=head2 num_format

Controls formatting of integers, as decimal or hex.  Can be any single
placeholder known to sprintf, like '%d', '%x', or '%X'.

=head2 max_waste_ratio

Permissible ratio of empty lookup table elements vs. populated elements.
If there would be more empty cells than that, a different algorithm will be
chosen.  The default is 2, meaning that the table must be at least 1/3
populated.

=head2 caseless

Default for the C<caseless> option of L</generate_lookup_by_name>.

Only the case of the ASCII letters is ignored, regardless of the locale of the
program.  The decision trees, sorted tables and hash tables are built from the
names when the code is generated, so the comparison at runtime has to follow
the same rules they were built with.

=head2 prefixless

Default for the C<prefixless> option of L</generate_lookup_by_name>.

=head2 lookup_by_value

Boolean, default true.  Set this to false if you only look up values by name.
Then L</generate_static_tables> omits anything that only serves a lookup by
value, and L</generate_lookup_by_value> dies.  This is also appropriate when
the real values come from C headers and aren't known to this object, since the
generated lookup depends on knowing which values are equal and their order.

=head2 helper_section

Output section name into which shared helper functions are written.

Algorithms C<bsearch> and C<hashtable> call a helper function that is shared
by every enum.  Where its definition goes depends on this attribute:

=over

=item not specified

If the code is being generated from within a template (or the C<output> option
was given), a C<static> definition is written once to the C<private_decl>
section of the output.  Otherwise it is the same as C<undef>.

=item C<undef>

A C<static> definition is returned by L</generate_static_tables> following the
tables, guarded by a macro to prevent duplicates.  Use this when the lookup
functions are going into a header, since then the helper has to be there too.

=item C<'private_decl'>

Same as not specified, but dies if there is no output object.

=item any other section name

One external definition is written to that section, and an C<extern>
declaration is returned by L</generate_static_tables>.  Use this to share one
instance of the helper among many compilation units, by directing that section
to its own file.

=back

The C<static> definitions are guarded by a macro in every case.

=head2 algorithm

One of 'bsearch', 'hashtable', 'switch'.

For each, the enum is stored in an array of string/value pairs (unless the
values match the array index, then they get omitted).  If this happens to be
the sorted order of the names or sorted order of the values, those
optimizations are taken into account.  Otherwise, the algorithm operates as
follows:

=over

=item bsearch

The enum array is written in order of the names, and each lookup is a call to
one binary search function that is shared by all enums (see L</helper_section>).
Secondary arrays of integers that refer back to the enum array are built for
the orderings that differ from that: the order of the values, and the order of
the names without regard to case, if that is different.  This results in the
least code per enum.

The array for caseless order is only generated if L</caseless> is set, or the
option is passed to L</generate_static_tables>.

A lookup by value is generated without the shared function if L</type> is not
a standard integer type of known signedness (C<int>, C<unsigned long>,
C<int16_t>, C<size_t>, etc.), and falls back to C<switch> if the order of the values can't be
determined, which is when they are expressions without a common base.

=item hashtable

A perfect hash table is built for the names, so that a lookup computes one
hash of the input string, reads one slot of the table, and compares the string
to one name.  The lookup is a call to a function shared by all enums (see
L</helper_section>).  This is the best choice for enums with hundreds or
thousands of names, where C<switch> generates a large amount of code and
C<bsearch> needs many comparisons.  The table adds about 3 bytes per name
(twice that for L</prefixless>) and the enum is limited to 32767 values.

The table is specific to the L</caseless> and L</prefixless> settings, so if
you pass those as options, pass the same ones to L</generate_static_tables>
and L</generate_lookup_by_name>.

The table is built with the "hash and displace" method of Rasmus Pagh, using
a multiplicative string hash (the same form as Daniel J. Bernstein's "djb2")
finished with the mixing function of Austin Appleby's MurmurHash3.

Lookup by value is generated the same as for C<switch>.

=item switch

The lookup functions will be built using a combination of C 'switch' statements
and binary character-comparison 'if' statements.  This results in the absolute
fastest performance, but may generate a fair amount of parsing code.

=back

=head2 is_symbolic

True if one if your values is an expression instead of a constant integer.
In this case, only the switch algorithm can be used for lookups.

=head2 is_sequential

Read-only, calculated by whether all the values have adjacent numeric values.

=head2 is_sequentialish

Read-only, calculated by whether all the values can be stored in an array at
the offset of their numeric value without wasting more than C<max_waste_factor>
elements.

=head2 generate_declaration

  @code_lines= $enum->generate_declaration(%options);

Return either a list of C<< #define NAME ... >> or the lines of a C++ 
C<< enum Foo { ... } >>.

=head2 generate_static_tables

  @code_lines= $enum->generate_static_tables(%options);

Return lines of code that declare the tables needed for the lookups.  This
always includes a table of name/value pairs, and for algorithm C<bsearch> may
also include arrays which list the rows of that table in other orders, and
the declaration or definition of the shared search function.

Options C<caseless> and C<helper_section> override the attributes of the same
name.  Option C<output> is the L<CodeGen::Cpppp::Output> that receives the
helper section, if you aren't calling this from a template.

=head2 generate_lookup_by_value

  @code_lines= $enum->generate_lookup_by_value(%options);

Return lines of code that return a C<< const char * >> of the name associated 
with a value.  The variable holding the value is named 'value' by default, and
the implementation returns NULL if this value does not have a name.

=head2 generate_lookup_by_name

  @code_lines= $enum->generate_lookup_by_name(%options);

Return lines of code that take a name in a variable C<str>, C<len> bytes long,
and store the enum value for that name into a variable C<value_out> and then
return true (if found) or false if not found.

The code declares a variable C<test_el> which holds the index of the matching
row of the value table, or -1 if there was no match.  The string does not need
to be NUL-terminated.  For algorithm C<switch>, the code uses C<memcmp> from
C<string.h>, and with the C<caseless> option, the type C<size_t>.

Options:

=over

=item return

Pass a false value to omit the final C<return> statement, so that the code can
be placed in the middle of a function.  Your code can then test whether
C<< test_el >= 0 >>.

=item idx_var

Name of the variable to declare for the index of the matching row.  Default
C<test_el>.  You need to change this in order to use more than one lookup in
the same C scope.

=item value_var

Name of a variable which receives the enum value on a successful match.
The default is to store the value to C<*value_out> if that pointer is not NULL.

=item caseless

Match names case-insensitively.  It is an error if two names differ only by
case, unless they have the same value.  The string is first copied to a buffer
while converting it to the case of the enum's names, so the lookup is most
efficient when the names are entirely upper case or entirely lower case.

=item prefixless

Also match names which lack the L</prefix>.  It is an error if a name without
its prefix is the same as some other name, unless they have the same value.

=item str_ptr

Name of the variable holding the string.  Default C<str>.

=item len_var

Name of the variable holding the length of the string.  Default C<len>.

=back

=head1 AUTHOR

Michael Conrad <mike@nrdvana.net>

=head1 VERSION

version 0.006

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Michael Conrad.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
