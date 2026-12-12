#include "generator/rule/alternation_terminal_rule.h"

// ---------------------------------------------------------------------------

const bool Alternation_Terminal_Rule::Check_For_String()
{
  if (!Is_Valid())
    return false;

  m_string_count++;

  const string *token = Set_Value(m_string_count - 1);

  if (token == NULL)
    return false;

  m_token = token;

  return true;
}
