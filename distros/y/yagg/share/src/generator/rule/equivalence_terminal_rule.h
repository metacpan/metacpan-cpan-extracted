#ifndef EQUIVALENCE_TERMINAL_RULE_H
#define EQUIVALENCE_TERMINAL_RULE_H

#include <map>

#include "generator/rule/alternation_terminal_rule.h"

// A terminal whose values are interchangeable, such as [ "x" | "y" ] or
// [ "var_#" ]. Strings that differ only by renaming values aren't generated
// twice: an instance can only take a value if every smaller one is in use
// by some instance of the same terminal.
class Equivalence_Terminal_Rule : public Alternation_Terminal_Rule
{
public:
  virtual void Reset_String();
  virtual const bool Check_For_String();
  virtual void Release_Claims();

  // How many values it has, counting no further than in_maximum. For the
  // sampler, on an instance of its own: it changes the current value.
  unsigned int Values_Up_To(const unsigned int in_maximum);

protected:
  // in_counts is the generated class's own map, shared by its instances:
  // how many instances currently hold each value, numbered from 1
  Equivalence_Terminal_Rule(map<unsigned int, unsigned int> &in_counts);

  void Release_Claim();

  map<unsigned int, unsigned int> &m_counts;

  // The value this instance holds in m_counts, or 0 if none
  unsigned int m_claimed;
};

#endif // EQUIVALENCE_TERMINAL_RULE_H
