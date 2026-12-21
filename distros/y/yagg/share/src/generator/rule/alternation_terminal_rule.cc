#include "generator/rule/alternation_terminal_rule.h"
#include "generator/forest/forest.h"
#include <sstream>

using namespace std;

//----------------------------------------------------------------------------------------------------------------------

const bool Alternation_Terminal_Rule::Check_For_String()
{
  if (!Is_Valid())
    return false;

  m_string_count++;

  const string *token = Set_Value(m_string_count - 1);

  if (token == nullptr)
    return false;

  m_token = token;

  return true;
}

//----------------------------------------------------------------------------------------------------------------------

string Alternation_Terminal_Rule::Decimal_String(const long long in_value, const unsigned int in_decimals)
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

//----------------------------------------------------------------------------------------------------------------------

unsigned int Alternation_Terminal_Rule::Generator_Value_Count(const Forest_Symbol &in_terminal)
{
  if (Requested_Roots().empty())
    return Requested_Length();

  return Forest::Most_Occurrences(Requested_Roots(), Requested_Length(), in_terminal);
}
