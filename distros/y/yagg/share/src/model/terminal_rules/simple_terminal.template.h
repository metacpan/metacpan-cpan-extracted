#ifndef yagg_[[[$terminal]]]_h
#define yagg_[[[$terminal]]]_h

#include "generator/rule/simple_terminal_rule.h"
#include "generator/rule/rule_type.h"
#include <deque>
#include <string>
#include "model/utility/terminal_utility.h"

class yagg_[[[$terminal]]] : public Simple_Terminal_Rule
{
public:
  // How the nonterminals that use this terminal make it
  static const Rule_Type type;

  yagg_[[[$terminal]]]();

[[[
if (defined $nonpointer_return_type)
{
  $OUT .= "  virtual const $return_type Get_Value();";
}
else
{
  $OUT .= "  virtual const $return_type& Get_Value();";
}
]]]

protected:
  static std::deque<std::string>& Tokens();
[[[
if (defined $nonpointer_return_type)
{
  $OUT .= "  $nonpointer_return_type return_value;";
}
else
{
  $OUT .= "  $return_type return_value;";
}
]]]
};

#endif // yagg_[[[$terminal]]]_h
