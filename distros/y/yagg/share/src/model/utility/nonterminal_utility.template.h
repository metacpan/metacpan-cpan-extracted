#ifndef [[[ $file_type ]]]_utility_h
#define [[[ $file_type ]]]_utility_h

// For classes of terminal values defined in the .yg file's code
#include "generator/rule/terminal_values.h"

[[[ $head ]]]

// yacc's value type, for grammars without %union or api.value.type, unless
// the grammar's code defines it
#ifndef YYSTYPE
#define YYSTYPE int
#endif

#endif // [[[ $file_type ]]]_utility_h
