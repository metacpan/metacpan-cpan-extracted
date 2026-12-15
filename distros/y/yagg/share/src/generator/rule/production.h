#ifndef PRODUCTION_H
#define PRODUCTION_H

#include "generator/rule/rule_type.h"
#include "generator/rule_list/rule_list.h"

// What a generated nonterminal says about its productions. Each production is a row in a table: its length, the types
// of its rules, and how to make the rule list that holds them. Generated_Nonterminal_Rule does the rest, so that the
// generated code is mostly data and actions.

//----------------------------------------------------------------------------------------------------------------------

// One production. "exact" is whether its strings have only the length "length", or are at least that long. "create"
// makes the rule list without its rules: a Rule_List, one of the value classes below, or a class of the production's
// own when it has an action.
struct Production_Info
{
  bool exact;
  unsigned int length;
  Rule_List *(*create)();
  const Rule_Type *const *rules;
  unsigned int rule_count;
};

template <class T> Rule_List *Create_Production()
{
  return new T;
}

//----------------------------------------------------------------------------------------------------------------------

// A production of a nonterminal with a value. The nonterminal finds the value of its current production through this.
template <class T> class Valued_Rule_List : public Rule_List
{
public:
  virtual const T Get_Value() const = 0;
};

// A production with its own $$, which its action sets
template <class T> class Stored_Value : public Valued_Rule_List<T>
{
public:
  const T Get_Value() const { return dollar_dollar; }

protected:
  T dollar_dollar;
};

// The same for a $$ declared as a pointer, T *: it starts out pointing at a new T, which the production owns
template <class T> class Owned_Value : public Valued_Rule_List<T *>
{
public:
  Owned_Value() : dollar_dollar(new T) {}
  ~Owned_Value() { delete dollar_dollar; }

  T *const Get_Value() const { return dollar_dollar; }

protected:
  T *dollar_dollar;
};

// A production without an action whose first rule has the nonterminal's type: like bison's default $$ = $1, it passes
// on the value of its first rule
template <class T, class First> class Passed_Value : public Valued_Rule_List<T>
{
public:
  const T Get_Value() const { return ((First *)(*this)[0])->Get_Value(); }
};

#endif // PRODUCTION_H
