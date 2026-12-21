#include "model/terminal_rules/[[[$rule_file_name{$terminal}]]].h"
#include <sstream>
#include <deque>
[[[
$OUT .= "#include <map>\n" if $equivalence;
chomp $OUT;
'';
]]]

using namespace std;

//----------------------------------------------------------------------------------------------------------------------

const Rule_Type yagg_[[[$terminal]]]::type =
  {&Create_Rule<yagg_[[[$terminal]]]>, &Terminal_Symbol<yagg_[[[$terminal]]]>};

//----------------------------------------------------------------------------------------------------------------------

// The strings of this terminal's values, shared by its instances. A deque, so that adding one doesn't move the others.
// A local static, so that it exists before any instance does.
deque<string>& yagg_[[[$terminal]]]::Tokens()
{
  static deque<string> tokens;

  return tokens;
}

[[[
if ($equivalence)
{
  $OUT .= <<EOF;

//----------------------------------------------------------------------------------------------------------------------

map<unsigned int, unsigned int> yagg_${terminal}::counts;
EOF
}

if (defined $class)
{
  $OUT .= <<EOF;

//----------------------------------------------------------------------------------------------------------------------

$class& yagg_${terminal}::Values()
{
  static $class values;

  return values;
}

EOF
}

chomp $OUT;
'';
]]]

//----------------------------------------------------------------------------------------------------------------------

const string* yagg_[[[$terminal]]]::Set_Value(const unsigned int in_index)
{
[[[
if (defined $class)
{
  $OUT .= <<EOF;

  if (!Values().Value(in_index, return_value))
    return nullptr;
EOF
}

elsif (defined $range)
{
  # The value is a whole number of 10^-decimals, which is exact. It only becomes a number of the terminal's type at the
  # end.
  my $count = $range->{'count'};
  my $decimals = $range->{'decimals'};
  my $type = defined $nonpointer_return_type ? $nonpointer_return_type : $return_type;
  my $is_string = $return_type eq 'string'
    && (!defined $nonpointer_return_type || $nonpointer_return_type eq 'string');

  $OUT .= "  if (in_index >= ${count}u)\n    return nullptr;\n\n";

  if (defined $range->{'values'})
  {
    $OUT .= "  static const long long values[] = {\n";
    my @values = map { "${_}LL" } @{$range->{'values'}};

    while (my @line = splice(@values, 0, 6))
    {
      $OUT .= "    " . join(', ', @line) . (@values ? ",\n" : "\n");
    }

    $OUT .= "  };\n\n  const long long value = values[in_index];\n";
  }
  else
  {
    $OUT .= "  const long long value = $range->{'start'}LL +\n"
      . "    static_cast<long long>(in_index) * $range->{'step'}LL;\n";
  }

  # Each instance asks for the values in order, so the strings of all the values before this one are already there
  my $push = "\n  if (Tokens().size() <= in_index)\n";

  if ($range->{'kind'} eq 'float')
  {
    $push .= "    Tokens().push_back(Decimal_String(value, $decimals));\n";
  }
  else
  {
    $push .= "  {\n    stringstream temp_stream;\n    temp_stream << value;\n"
      . "    Tokens().push_back(temp_stream.str());\n  }\n";
  }

  if ($is_string)
  {
    $OUT .= $push . "\n  return_value = Tokens()[in_index];\n";
  }

  elsif ($range->{'kind'} eq 'float')
  {
    # Both are exact in a double, so the quotient is the double nearest the value as printed
    $OUT .= "\n  return_value = static_cast<$type>(value / 1e$decimals);\n" . $push;
  }
  else
  {
    $OUT .= "\n  return_value = static_cast<$type>(value);\n" . $push;
  }

  $OUT .= "\n  return &Tokens()[in_index];\n}\n";
}

elsif (defined $generator_prefix)
{
  # Values are the literals before the generator, then ones made as needed: the prefix, the value's number from 1, and
  # the suffix. An equivalence generator makes as many as the string needs. An alternation generator makes as many as
  # the most times it can appear in a string of the length being generated, found when a reset asks for the first value
  # again.
  my @literals = @strings[0 .. $#strings - 1];
  my $literal_count = scalar @literals;
  my $type = defined $nonpointer_return_type ? $nonpointer_return_type : $return_type;
  my $is_string = $return_type eq 'string' && (!defined $nonpointer_return_type || $nonpointer_return_type eq 'string');

  $OUT .= <<EOF unless $equivalence;
  static unsigned int value_count = 0;
  if (in_index == 0)
    value_count = Generator_Value_Count(Terminal_Symbol<yagg_$terminal>());

EOF

  if (@literals)
  {
    $OUT .= "  if (in_index < ${literal_count}u)\n  {\n    switch (in_index)\n    {\n";
    for my $i (0 .. $#literals)
    {
      $OUT .= "      case $i : return_value = $literals[$i]; break;\n";
    }
    $OUT .= "    }\n\n    if (Tokens().size() <= in_index)\n";

    if ($is_string)
    {
      $OUT .= "      Tokens().push_back(return_value);\n";
    }
    else
    {
      $OUT .= "    {\n      stringstream temp_stream;\n      temp_stream << return_value;\n"
        . "      Tokens().push_back(temp_stream.str());\n    }\n";
    }

    $OUT .= "\n    return &Tokens()[in_index];\n  }\n\n";
  }

  my $number = @literals ? "in_index - ${literal_count}u" : 'in_index';
  $OUT .= "  if ($number >= value_count)\n    return nullptr;\n\n" unless $equivalence;

  $OUT .= "  if (Tokens().size() <= in_index)\n  {\n    stringstream temp_stream;\n    temp_stream";
  $OUT .= " << \"$generator_prefix\"" if $generator_prefix ne '';
  $OUT .= " << $number + 1";
  $OUT .= " << \"$generator_suffix\"" if $generator_suffix ne '';
  $OUT .= ";\n    Tokens().push_back(temp_stream.str());\n  }\n\n";

  # A bare "#" makes the numbers 1, 2, 3 and so on, which can have a numeric %token type
  if ($generator_prefix eq '' && $generator_suffix eq '' && !$is_string)
  {
    $OUT .= "  return_value = static_cast<$type>($number + 1);\n";
  }
  else
  {
    $OUT .= "  return_value = Tokens()[in_index];\n";
  }

  $OUT .= "\n  return &Tokens()[in_index];\n}\n";
}
else
{
  $OUT .= "  switch (in_index)\n  {\n";
  for my $i (0 .. $#strings)
  {
    $OUT .= "    case $i : return_value = $strings[$i]; break;\n";
  }

  $OUT .= "    default : return nullptr;\n  }\n";
}

unless (defined $generator_prefix || defined $range)
{
  # Each instance asks for the values in order, so the strings of all the values before this one are already there
  if ($return_type eq 'string'
    && (!defined $nonpointer_return_type || $nonpointer_return_type eq 'string'))
  {
    $OUT .= <<EOF;

  if (Tokens().size() <= in_index)
    Tokens().push_back(return_value);

  return &Tokens()[in_index];
}

EOF
  }
  else
  {
    $OUT .= <<EOF;

  if (Tokens().size() <= in_index)
  {
    stringstream temp_stream;
    temp_stream << return_value;
    Tokens().push_back(temp_stream.str());
  }

  return &Tokens()[in_index];
}

EOF
  }
}

chomp $OUT;
'';
]]]

  //--------------------------------------------------------------------------------------------------------------------

[[[
if (defined $nonpointer_return_type)
{
  $OUT .= <<EOF;
const $return_type yagg_${terminal}::Get_Value()
{
  Set_Accessed(true);

  return &return_value;
}

EOF
}
else
{
  $OUT .= <<EOF;
const $return_type& yagg_${terminal}::Get_Value()
{
  Set_Accessed(true);

  return return_value;
}

EOF
}

chomp $OUT;
'';
]]]
