#ifndef yagg_[[[$nonterminal]]]_h
#define yagg_[[[$nonterminal]]]_h

#include "generator/rule/nonterminal_rule.h"
#include "model/utility/nonterminal_utility.h"

#include "generator/forest/forest.h"
#include "generator/sampler/sampler.h"

#include <list>

using namespace std;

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
]]]
  virtual void Reset_String();

  virtual const bool Check_For_String();
  virtual void Append_Tokens(string &out_string) const;

  // This nonterminal's productions, for the lazy shared forest
  static const Forest_Symbol& Symbol();

protected:
  // Whether the sampled derivation hasn't been given yet
  bool m_sample_first;

#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  // The current string, as a choice at each node of the forest. No search
  // and no stored strings: the tokens are written out from the forest.
  Forest_Cursor m_cursor;
  bool m_first_string;
  bool m_exhausted;
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION

[[[
foreach my $i (1..$#productions+1)
{
  $OUT .= "  match_$i *m_$i;\n";
}
]]]};

#endif // yagg_[[[$nonterminal]]]_h
