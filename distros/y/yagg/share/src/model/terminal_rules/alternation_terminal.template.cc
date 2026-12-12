#include "model/terminal_rules/[[[$terminal]]].h"
#include <sstream>
#include <deque>
[[[
$OUT .= "#include <map>\n" if $equivalence;
chomp $OUT;
'';
]]]

using namespace std;

// ---------------------------------------------------------------------------

// The strings of this terminal's values, shared by its instances. A deque,
// so that adding one doesn't move the others. A local static, so that it
// exists before any instance does.
deque<string>& yagg_[[[$terminal]]]::Tokens()
{
  static deque<string> tokens;

  return tokens;
}
[[[
if ($equivalence)
{
  $OUT .= <<EOF;

// ---------------------------------------------------------------------------

map<unsigned int, unsigned int> yagg_${terminal}::counts;
EOF
}

if (defined $range && $range->{'kind'} eq 'float')
{
  $OUT .= <<'EOF';

// ---------------------------------------------------------------------------

// A value counted in 10^-decimals, as text, so that it prints as written:
// 0.3 and not 0.30000000000000004
static string Decimal_String(const long long in_value,
  const unsigned int in_decimals)
{
  stringstream digits;
  digits << (in_value < 0 ? -in_value : in_value);

  string text = digits.str();
  if (in_decimals > 0)
  {
    if (text.size() <= in_decimals)
      text.insert(0, in_decimals + 1 - text.size(), '0');
    text.insert(text.size() - in_decimals, ".");
  }

  return (in_value < 0 ? "-" : "") + text;
}
EOF
}

if (defined $class)
{
  $OUT .= <<EOF;

// ---------------------------------------------------------------------------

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

// ---------------------------------------------------------------------------

const string* yagg_[[[$terminal]]]::Set_Value(const unsigned int in_index)
{
[[[
if (defined $class)
{
  $OUT .= <<EOF;
  if (!Values().Value(in_index, return_value))
    return NULL;
EOF
}
elsif (defined $range)
{
  # The value is a whole number of 10^-decimals, which is exact. It only
  # becomes a number of the terminal's type at the end.
  my $count = $range->{'count'};
  my $decimals = $range->{'decimals'};
  my $type = defined $nonpointer_return_type ? $nonpointer_return_type : $return_type;
  my $is_string = $return_type eq 'string' &&
    (!defined $nonpointer_return_type || $nonpointer_return_type eq 'string');

  $OUT .= "  if (in_index >= ${count}u)\n    return NULL;\n\n";

  if (defined $range->{'values'})
  {
    $OUT .= "  static const long long values[] = {\n";
    my @values = map { "${_}LL" } @{ $range->{'values'} };
    while (my @line = splice(@values, 0, 6))
    {
      $OUT .= "    " . join(', ', @line) . (@values ? ",\n" : "\n");
    }
    $OUT .= "  };\n\n  const long long value = values[in_index];\n";
  }
  else
  {
    $OUT .= "  const long long value = $range->{'start'}LL +\n" .
      "    static_cast<long long>(in_index) * $range->{'step'}LL;\n";
  }

  # Each instance asks for the values in order, so the strings of all the
  # values before this one are already there
  my $push = "\n  if (Tokens().size() <= in_index)\n";
  if ($range->{'kind'} eq 'float')
  {
    $push .= "    Tokens().push_back(Decimal_String(value, $decimals));\n";
  }
  else
  {
    $push .= "  {\n    stringstream temp_stream;\n    temp_stream << value;\n" .
      "    Tokens().push_back(temp_stream.str());\n  }\n";
  }

  if ($is_string)
  {
    $OUT .= $push . "\n  return_value = Tokens()[in_index];\n";
  }
  elsif ($range->{'kind'} eq 'float')
  {
    # Both are exact in a double, so the quotient is the double nearest the
    # value as printed
    $OUT .= "\n  return_value = static_cast<$type>(value / 1e$decimals);\n" .
      $push;
  }
  else
  {
    $OUT .= "\n  return_value = static_cast<$type>(value);\n" . $push;
  }

  $OUT .= "\n  return &Tokens()[in_index];\n}\n";
}
elsif (defined $generator_prefix)
{
  # Values are made as needed: the prefix, the value's number from 1, and
  # the suffix. The value is the string itself.
  $OUT .= <<EOF;
  if (Tokens().size() <= in_index)
  {
    stringstream temp_stream;
EOF
  $OUT .= "    temp_stream";
  $OUT .= " << \"$generator_prefix\"" if $generator_prefix ne '';
  $OUT .= " << in_index + 1";
  $OUT .= " << \"$generator_suffix\"" if $generator_suffix ne '';
  $OUT .= ";\n";
  $OUT .= <<EOF;
    Tokens().push_back(temp_stream.str());
  }

  return_value = Tokens()[in_index];

  return &Tokens()[in_index];
}
EOF
}
else
{
  $OUT .= "  switch (in_index)\n  {\n";
  for my $i (0 .. $#strings)
  {
    $OUT .= "    case $i : return_value = $strings[$i]; break;\n";
  }
  $OUT .= "    default : return NULL;\n  }\n";
}

unless (defined $generator_prefix || defined $range)
{
  # Each instance asks for the values in order, so the strings of all the
  # values before this one are already there
  if ($return_type eq 'string' &&
      (!defined $nonpointer_return_type || $nonpointer_return_type eq 'string'))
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

// ---------------------------------------------------------------------------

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
