#ifndef SIMPLE_TERMINAL_RULE_H
#define SIMPLE_TERMINAL_RULE_H

#include "generator/rule/terminal_rule.h"

// A terminal with one value, such as "=" return EQUAL. The generated class
// sets m_token (and its value) once, in its constructor.
class Simple_Terminal_Rule : public Terminal_Rule
{
public:
  virtual const bool Check_For_String();
};

#endif // SIMPLE_TERMINAL_RULE_H
