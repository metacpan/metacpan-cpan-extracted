#ifndef GENERATED_NONTERMINAL_RULE_H
#define GENERATED_NONTERMINAL_RULE_H

#include <typeinfo>
#include <vector>

using namespace std;

#include "generator/rule/nonterminal_rule.h"
#include "generator/rule/production.h"

class Forest_Cursor;

// The base class of the nonterminals that yagg writes. A nonterminal only gives its table of productions and its forest
// symbol; this class makes the productions it needs for a length, and fills in the forest symbol.
class Generated_Nonterminal_Rule : public Nonterminal_Rule
{
public:
  virtual ~Generated_Nonterminal_Rule();

  virtual void Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule = nullptr);

protected:
  typedef const Forest_Symbol &(*Symbol_Getter)();

  Generated_Nonterminal_Rule(const Production_Info *in_productions, const unsigned int in_production_count,
                             const Symbol_Getter in_symbol);

  // A nonterminal's forest symbol, made the first time it is asked for, with its productions. Its rules' symbols may
  // need the nonterminal's while its productions are added, which "io_adding" catches.
  static const Forest_Symbol &Find_Symbol(Forest_Symbol *&io_symbol, bool &io_adding, const type_info &in_type,
                                          const Production_Info *in_productions,
                                          const unsigned int in_production_count);

  static Rule_List *Make_Production(const Production_Info &in_info, const unsigned int in_number);
  static vector<const Forest_Symbol *> Children_Symbols(const Production_Info &in_info);

  const Production_Info *m_production_info;
  const unsigned int m_production_count;
  const Symbol_Getter m_symbol;

  // The productions made so far, by number. They are only made when a length first needs them.
  vector<Rule_List *> m_productions;
};

//----------------------------------------------------------------------------------------------------------------------

// A nonterminal with a value: its value is its current production's
template <class T> class Valued_Nonterminal_Rule : public Generated_Nonterminal_Rule
{
public:
  virtual const T Get_Value()
  {
    Set_Accessed(true);
    return static_cast<const Valued_Rule_List<T> *>(*m_current_rule_list)->Get_Value();
  }

protected:
  Valued_Nonterminal_Rule(const Production_Info *in_productions, const unsigned int in_production_count,
                          const Symbol_Getter in_symbol)
      : Generated_Nonterminal_Rule(in_productions, in_production_count, in_symbol)
  {
  }
};

//----------------------------------------------------------------------------------------------------------------------

// A nonterminal whose strings are the same wherever it is used, so that they come from the shared forest (see
// generator/forest/forest.h) instead of a search through its productions
class Caching_Nonterminal_Rule : public Generated_Nonterminal_Rule
{
public:
  virtual ~Caching_Nonterminal_Rule();

  virtual void Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule = nullptr);
  virtual void Reset_String();

  virtual const bool Check_For_String();
  virtual void Append_Tokens(string &out_string) const;

protected:
  Caching_Nonterminal_Rule(const Production_Info *in_productions, const unsigned int in_production_count,
                           const Symbol_Getter in_symbol);

  // Whether the sampled derivation hasn't been given yet
  bool m_sample_first;

#ifndef DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
  // The current string, as a choice at each node of the forest. No search and no stored strings: the tokens are written
  // out from the forest. A pointer, so that the generated nonterminals don't need the forest's header.
  Forest_Cursor *m_cursor;
  bool m_first_string;
  bool m_exhausted;
#endif // DISABLE_GENERATED_STRING_CACHING_OPTIMIZATION
};

#endif // GENERATED_NONTERMINAL_RULE_H
