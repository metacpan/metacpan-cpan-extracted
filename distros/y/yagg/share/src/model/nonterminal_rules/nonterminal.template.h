#ifndef yagg_[[[$nonterminal]]]_h
#define yagg_[[[$nonterminal]]]_h

#include "generator/rule/generated_nonterminal_rule.h"
#include "model/utility/nonterminal_utility.h"

class yagg_[[[$nonterminal]]] : public [[[$base_class]]]
{
public:
[[[
# A production with an action is a class of its own, defined in the .cc file
foreach my $i (1 .. @productions)
{
  $OUT .= "  class action_$i;\n" if $productions[$i - 1]{'has class'};
}
]]]
  yagg_[[[$nonterminal]]]();

  static const Forest_Symbol &Symbol();

  // How the nonterminals that use this one make it
  static const Rule_Type type;

private:
  // Its productions, and their rules' types one production after another
  static const Production_Info productions[];
[[[
$OUT .= "  static const Rule_Type *const rules[];\n" if grep { @{$_->{'rules'}} } @productions;
'';
]]]};

#endif // yagg_[[[$nonterminal]]]_h
