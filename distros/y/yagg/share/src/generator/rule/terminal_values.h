#ifndef TERMINAL_VALUES_H
#define TERMINAL_VALUES_H

// The base class for a terminal's values supplied by the user's own class,
// named in the .lg file:
//
//   class Nouns return NOUN;
//   [ class Variable_Names ] return VARIABLE;
//
// T is the terminal's type: its %token type in the .y file without any
// pointer, or string if it has none. One instance of the class is shared
// by every instance of the terminal.
template <class T>
class Terminal_Values
{
public:
  virtual ~Terminal_Values() {}

  // Set out_value to the value at in_index, counting from 0, and return
  // true, or return false if there is no value at in_index (and so none
  // after it either). The generator asks for indexes in order from 0, and
  // may ask for the same index again later. The string printed for a value
  // is what operator<< writes for it.
  virtual bool Value(const unsigned int in_index, T &out_value) = 0;
};

#endif // TERMINAL_VALUES_H
