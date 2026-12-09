#include "model/terminal_rules/[[[$terminal]]].h"
[[[
if ($return_type ne 'string' ||
    defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
{
  $OUT .= "#include <sstream>";
}
]]]
#include <cassert>
#include <list>
#include <deque>
#include <map>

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

map<unsigned int, unsigned int> [[[$terminal]]]::counts;

// ---------------------------------------------------------------------------

void [[[$terminal]]]::Release_Claim()
{
  if (m_claimed == 0)
    return;

  if (counts[m_claimed] == 1)
    counts.erase(m_claimed);
  else
    counts[m_claimed]--;

  m_claimed = 0;
}

// ---------------------------------------------------------------------------

// Resetting starts the values again from the first, so give up the value
// this instance holds. Otherwise it would stay in counts, letting other
// instances use values that should not be available yet.

void [[[$terminal]]]::Reset_String()
{
  Release_Claim();

  Terminal_Rule::Reset_String();
}

// ---------------------------------------------------------------------------

const bool [[[$terminal]]]::Check_For_String()
{
  if (!Is_Valid())
    return false;

  Release_Claim();

  m_string_count++;

  if (m_string_count > counts.size() + 1 || m_string_count > [[[$size]]])
    return false;

  counts[m_string_count]++;
  m_claimed = m_string_count;

  switch (m_string_count)
  {
[[[
for (my $i = 1; $i-1 < $size; $i++)
{
  $OUT .=<<"EOF";
    case $i :
    {
      return_value = $strings[$i-1];
      break;
    }
EOF
}
]]]
  }

[[[
if ($return_type ne 'string' ||
    defined $nonpointer_return_type && $nonpointer_return_type ne 'string')
{
  $OUT .= <<EOF;
  if (Tokens().size() < m_string_count)
  {
    stringstream temp_stream;
    temp_stream << return_value;
    Tokens().push_back(temp_stream.str());
  }

  m_token = &Tokens()[m_string_count - 1];
EOF
}
else
{
  $OUT .= <<EOF;
  if (Tokens().size() < m_string_count)
    Tokens().push_back(return_value);

  m_token = &Tokens()[m_string_count - 1];
EOF
}
]]]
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
