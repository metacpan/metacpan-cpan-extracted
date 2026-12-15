#ifndef yagg_[[[$terminal]]]_h
#define yagg_[[[$terminal]]]_h

#include "generator/rule/[[[ $equivalence ? 'equivalence' : 'alternation' ]]]_terminal_rule.h"
#include "generator/rule/rule_type.h"
#include <deque>
#include <string>
#include "model/utility/terminal_utility.h"
[[[
$OUT .= "\n#include <map>\n" if $equivalence;
$OUT .= "#include \"model/utility/nonterminal_utility.h\"\n"
  if defined $class && $class_in_grammar_file;
chomp $OUT;
'';
]]]

// Its values are numbered from 0. Set_Value says what each one is; the base class does the rest.
class yagg_[[[$terminal]]] : public [[[ $equivalence ? 'Equivalence' : 'Alternation' ]]]_Terminal_Rule
{
public:
  // How the nonterminals that use this terminal make it
  static const Rule_Type type;

[[[
$OUT .= "  yagg_${terminal}() : Equivalence_Terminal_Rule(counts) {}\n\n" if $equivalence;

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
  virtual const std::string* Set_Value(const unsigned int in_index);
  static std::deque<std::string>& Tokens();
[[[
$OUT .= <<EOF if $equivalence;

  // How many instances of this terminal currently hold each value
  static std::map<unsigned int, unsigned int> counts;
EOF

$OUT .= <<EOF if defined $class;

  // The user's class that supplies the values, shared by every instance
  static $class& Values();
EOF

$OUT .= "\n";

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
