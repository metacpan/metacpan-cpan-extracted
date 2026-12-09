#ifndef [[[$nonterminal]]]_h
#define [[[$nonterminal]]]_h

#include "generator/rule/nonterminal_rule.h"
#include "model/utility/nonterminal_utility.h"

#include <list>
#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
#include <map>
#include <vector>
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION

using namespace std;

class [[[$nonterminal]]] : public Nonterminal_Rule
{
[[[
for (my $i = 1; $i <= @productions; $i++)
{
  $OUT .= "  class match_$i;\n";
}
]]]
public:
  [[[$nonterminal]]]();
  virtual ~[[[$nonterminal]]]();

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

protected:
#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  // Caching implementation. The strings of one length are kept end to end
  // in one string, as Append_Tokens writes them, with where each one ends.
  struct Cached_Strings
  {
    string tokens;
    vector<string::size_type> ends;

    void swap(Cached_Strings &io_other)
    {
      tokens.swap(io_other.tokens);
      ends.swap(io_other.ends);
    }
  };

  static map<const unsigned int, Cached_Strings> m_generated_cache;
  static map<const unsigned int, Cached_Strings> m_intermediate_cache;
  static map<const unsigned int, searchable_list< [[[$nonterminal]]]* > > m_active_terminals;
  // The cache in use, and the number of the current string in it
  const Cached_Strings *m_cache;
  vector<string::size_type>::size_type m_current_string;
  bool m_first_cache_string;
  bool m_using_cache;
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION

[[[
foreach my $i (1..$#productions+1)
{
  $OUT .= "  match_$i *m_$i;\n";
}
]]]};

#endif // [[[$nonterminal]]]_h
