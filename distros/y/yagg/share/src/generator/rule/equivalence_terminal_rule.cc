#include "generator/rule/equivalence_terminal_rule.h"

//----------------------------------------------------------------------------------------------------------------------

Equivalence_Terminal_Rule::Equivalence_Terminal_Rule(map<unsigned int, unsigned int> &in_counts)
    : m_counts(in_counts), m_claimed(0)
{
}

//----------------------------------------------------------------------------------------------------------------------

unsigned int Equivalence_Terminal_Rule::Values_Up_To(const unsigned int in_maximum)
{
  unsigned int values = 0;
  while (values < in_maximum && Set_Value(values) != nullptr)
    values++;

  return values;
}

//----------------------------------------------------------------------------------------------------------------------

void Equivalence_Terminal_Rule::Release_Claim()
{
  if (m_claimed == 0)
    return;

  map<unsigned int, unsigned int>::iterator count = m_counts.find(m_claimed);

  if (count->second == 1)
    m_counts.erase(count);
  else
    count->second--;

  m_claimed = 0;
}

//----------------------------------------------------------------------------------------------------------------------

void Equivalence_Terminal_Rule::Release_Claims()
{
  Release_Claim();
}

//----------------------------------------------------------------------------------------------------------------------

// Resetting starts the values again from the first, so give up the value this instance holds. Otherwise it would stay
// in m_counts, letting other instances use values that should not be available yet.

void Equivalence_Terminal_Rule::Reset_String()
{
  Release_Claim();

  Terminal_Rule::Reset_String();
}

//----------------------------------------------------------------------------------------------------------------------

const bool Equivalence_Terminal_Rule::Check_For_String()
{
  if (!Is_Valid())
    return false;

  Release_Claim();

  m_string_count++;

  if (m_string_count > m_counts.size() + 1)
    return false;

  const string *token = Set_Value(m_string_count - 1);

  if (token == nullptr)
    return false;

  m_counts[m_string_count]++;
  m_claimed = m_string_count;
  m_token = token;

  return true;
}
