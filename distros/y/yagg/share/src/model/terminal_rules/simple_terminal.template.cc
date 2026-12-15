#include "model/terminal_rules/[[[$rule_file_name{$terminal}]]].h"
[[[
if ($return_type ne 'string'
  || defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
{
  $OUT .= "#include <sstream>";
}
]]]
#include <list>
#include <deque>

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

//----------------------------------------------------------------------------------------------------------------------

yagg_[[[$terminal]]]::yagg_[[[$terminal]]]()
{
  return_value = [[[ $strings[0] ]]];

[[[
if ($return_type ne 'string'
  || defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
{
  $OUT .= <<EOF;

  if (Tokens().empty())
  {
    stringstream temp_stream;
    temp_stream << return_value;
    Tokens().push_back(temp_stream.str());
  }

  m_token = &Tokens()[0];
EOF
}
else
{
  $OUT .= <<EOF;

  if (Tokens().empty())
    Tokens().push_back(return_value);

  m_token = &Tokens()[0];
EOF
}

chomp $OUT;
]]]
}

//----------------------------------------------------------------------------------------------------------------------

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
]]]
