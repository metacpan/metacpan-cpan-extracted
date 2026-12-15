#ifndef RULE_TYPE_H
#define RULE_TYPE_H

#include <typeinfo>
#include <type_traits>

class Rule;
class Equivalence_Terminal_Rule;
struct Forest_Symbol;

// How to make a rule of one generated class, and find its forest symbol. Each generated terminal and nonterminal has
// one, defined in its own .cc file, so that the nonterminals using it need only its declaration.
struct Rule_Type
{
  Rule *(*create)();
  const Forest_Symbol &(*symbol)();
};

template <class T> Rule *Create_Rule()
{
  return new T;
}

// The forest symbol of a terminal class, made the first time it is asked for. Defined in generator/forest/forest.cc.
const Forest_Symbol &Find_Terminal_Symbol(const std::type_info &in_type, Rule *(*in_make_terminal)(),
                                          const bool in_is_equivalence);

template <class T> const Forest_Symbol &Terminal_Symbol()
{
  return Find_Terminal_Symbol(typeid(T), &Create_Rule<T>, std::is_base_of<Equivalence_Terminal_Rule, T>::value);
}

#endif // RULE_TYPE_H
