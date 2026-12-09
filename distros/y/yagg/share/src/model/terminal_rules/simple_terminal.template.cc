#include "model/terminal_rules/[[[$terminal]]].h"
[[[
if ($return_type ne 'string' ||
    defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
{
  $OUT .= "#include <sstream>";
}
]]]
#include <list>
#include <deque>

using namespace std;

// ---------------------------------------------------------------------------

// The strings of this terminal's values, shared by its instances. A deque,
// so that adding one doesn't move the others. A local static, so that it
// exists before any instance does.
deque<string>& [[[$terminal]]]::Tokens()
{
  static deque<string> tokens;

  return tokens;
}

// ---------------------------------------------------------------------------

[[[$terminal]]]::[[[$terminal]]]()
{
  return_value = [[[ $strings[0] ]]];

[[[
if ($return_type ne 'string' ||
    defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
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

// ---------------------------------------------------------------------------

const bool [[[$terminal]]]::Check_For_String()
{
  m_string_count++;

  if (m_string_count > 1)
    return false;

  if (!Is_Valid())
    return false;

  return true;
}

// ---------------------------------------------------------------------------

[[[
if (defined $nonpointer_return_type)
{
  $OUT .= <<EOF;
const $return_type ${terminal}::Get_Value()
{
  Set_Accessed(true);

  return &return_value;
}
EOF
}
else
{
  $OUT .= <<EOF;
const $return_type& ${terminal}::Get_Value()
{
  Set_Accessed(true);

  return return_value;
}
EOF
}

chomp $OUT;
]]]
