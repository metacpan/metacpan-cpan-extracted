#include "generator/rule/simple_terminal_rule.h"

//----------------------------------------------------------------------------------------------------------------------

const bool Simple_Terminal_Rule::Check_For_String()
{
  m_string_count++;

  if (m_string_count > 1)
    return false;

  return Is_Valid();
}
