#ifndef ALTERNATION_TERMINAL_RULE_H
#define ALTERNATION_TERMINAL_RULE_H

#include "generator/rule/terminal_rule.h"

// A terminal whose values are numbered from 0, such as ( "+" | "-" ) return OPERATOR. Each string takes the next value,
// until Set_Value says there are no more. The generated class only says what the values are.
class Alternation_Terminal_Rule : public Terminal_Rule
{
public:
  virtual const bool Check_For_String();

protected:
  // Make the value at in_index the current one, so that Get_Value returns it, and return its string. Return nullptr if
  // there is no value at in_index, and so none after it either. Indexes are asked for in order from 0 after each reset.
  virtual const string* Set_Value(const unsigned int in_index) = 0;

  // A float range's value, counted in 10^-in_decimals, as text, so that it prints as written: 0.3 and not
  // 0.30000000000000004
  static string Decimal_String(const long long in_value, const unsigned int in_decimals);

  // How many values an alternation generator, ( "id_#" ), has: the most times that it can appear in a string of the
  // length being generated, since a string can't tell more values apart. The requested length when the start rules
  // aren't known.
  static unsigned int Generator_Value_Count(const Forest_Symbol &in_terminal);
};

#endif // ALTERNATION_TERMINAL_RULE_H
