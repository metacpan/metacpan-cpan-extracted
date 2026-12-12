#ifndef yagg_[[[$nonterminal]]]_h
#define yagg_[[[$nonterminal]]]_h

#include "generator/rule/nonterminal_rule.h"
#include "model/utility/nonterminal_utility.h"
[[[
$OUT .= qq{#include "generator/forest/forest.h"\n} if $has_forest;
]]]
class yagg_[[[$nonterminal]]] : public Nonterminal_Rule
{
[[[
for (my $i = 1; $i <= @productions; $i++)
{
  $OUT .= "  class match_$i;\n";
}
]]]
public:
  yagg_[[[$nonterminal]]]();
  virtual ~yagg_[[[$nonterminal]]]();

  virtual void Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule = NULL);
[[[
if (defined $return_type)
{
  $OUT .= "\n  virtual const $return_type Get_Value();\n";
}

# Built for the nonterminals above it that keep a forest
$OUT .= "\n  static const Forest_Symbol& Symbol();\n"
  if $has_forest;
]]]
protected:
[[[
foreach my $i (1..$#productions+1)
{
  $OUT .= "  match_$i *m_$i;\n";
}
]]]};

#endif // yagg_[[[$nonterminal]]]_h
