#include <iostream>
#include <sstream>
#include <map>
#include <string>
#include <vector>
#include "generator/checkpoint/checkpoint.h"
[[[
foreach my $rule (@{$grammar->{'NONTERMINALS'}})
{
  $OUT .= qq{#include "model/nonterminal_rules/$rule.h"\n};
}
foreach my $rule (@{$grammar->{'TERMINALS'}})
{
  $OUT .= qq{#include "model/terminal_rules/$rule.h"\n};
}

chomp $OUT;
]]]

using namespace std;

string chosen_rule;
map<string, Rule*> name_to_rule;

// ---------------------------------------------------------------------------

void Print_Strings(ostream &in_stream, Rule* in_rule)
{
  // The whole string, as tokens each followed by a NUL. It holds the previous
  // string, whose unchanged start is reused: consecutive strings usually
  // differ only near the end.
  static string tokens;
  // The string as printed: a space between tokens, except after a token that
  // ends in a newline
  static string output("--\n");
  // Where each character of tokens went in output, so that only the changed
  // end of tokens needs converting
  static vector<string::size_type> printed_at;

  Rule::Begin_Output();
  in_rule->Render(tokens);
  Rule::End_Output(tokens);

  // Start at the NUL before the first change: it may have ended the previous
  // string, and now separate tokens
  string::size_type from = Rule::First_Changed();
  if (from > printed_at.size())
    from = printed_at.size();
  if (from > 0)
    from--;

  output.resize(from > 0 ? printed_at[from] : 3);
  printed_at.resize(tokens.size());

  // Not a newline, so that an empty first token is followed by a space
  char previous = from > 0 ? tokens[from - 1] : ' ';

  for (string::size_type i = from; i < tokens.size(); i++)
  {
    printed_at[i] = output.size();

    const char c = tokens[i];
    if (c != '\0')
      output += c;
    else if (i + 1 < tokens.size() && previous != '\n')
      output += ' ';

    previous = c;
  }

  output += '\n';

  // No endl: flushing after every string made writing the output most of the
  // run time. Checkpoint flushes before each fork.
  in_stream.write(output.data(), output.size());
}

// ---------------------------------------------------------------------------

int main(int argc, char *argv[])
{
  // -n <count> stops after printing that many strings
  unsigned long maximum_strings = 0;

  if (argc >= 3 && string(argv[1]) == "-n")
  {
    istringstream count_string(argv[2]);
    if (!(count_string >> maximum_strings) || maximum_strings == 0)
    {
      cerr << "The -n option needs a positive number of strings\n";
      return 1;
    }

    argc -= 2;
    argv += 2;
  }

  if (argc != 2 && argc != 3)
  {
    cerr << "Usage: generate [-n count] [rule name] <length>\n";
    return 1;
  }

[[[
foreach my $rule (@{$grammar->{'NONTERMINALS'}})
{
  $OUT .= qq{  name_to_rule["$rule"] = new $rule();\n};
}
foreach my $rule (@{$grammar->{'TERMINALS'}})
{
  $OUT .= qq{  name_to_rule["$rule"] = new $rule();\n};
}
]]]
  map<string, unsigned int> name_to_minimum_length;
[[[
foreach my $rule (@{$grammar->{'NONTERMINALS'}})
{
  $OUT .= qq{  name_to_minimum_length["$rule"] = $minimum_lengths{$rule};\n};
}
foreach my $rule (@{$grammar->{'TERMINALS'}})
{
  $OUT .= qq{  name_to_minimum_length["$rule"] = 1;\n};
}
]]]
  unsigned int allowed_length;

  if (argc == 2)
  {
    chosen_rule = "[[[$starting_rule]]]";
    istringstream number_string(argv[1]);
    number_string >> allowed_length;
  }
  else
  {
    istringstream name_string(argv[1]);
    name_string >> chosen_rule;
    istringstream number_string(argv[2]);
    number_string >> allowed_length;
  }


  if (allowed_length < name_to_minimum_length[chosen_rule])
  {
    cerr << "You must provide a number greater than or equal to " <<
      name_to_minimum_length[chosen_rule] << endl;

    map<string, Rule*>::iterator a_rule;
    for (a_rule = name_to_rule.begin(); a_rule != name_to_rule.end(); a_rule++)
      delete a_rule->second;

    return 1;
  }

  cout << "Initializing grammar..." << endl;

  Rule::Set_Requested_Length(allowed_length);

  // Look the rule up once: a map lookup with a string key for every string
  // took about a quarter of the time for hexadecimal.yg
  Rule *root = name_to_rule[chosen_rule];
  root->Initialize(allowed_length);

  cout << "Generating strings..." << endl;

  // Counted in memory shared with any forked processes
  unsigned long strings_printed = 0;

  while((maximum_strings == 0 || strings_printed < maximum_strings) &&
        root->Check_For_String())
  {
#ifdef SHORT_RULE_TRACE
    Print_Strings(cerr,root);
#endif // SHORT_RULE_TRACE
    Print_Strings(cout,root);
    strings_printed = Checkpoint::Count_String();
  }

  // When -n stops the search early, this may be a forked process. End them
  // all.
  if (maximum_strings != 0 && strings_printed >= maximum_strings)
    Checkpoint::Finish_Early();

  map<string, Rule*>::iterator a_rule;
  for (a_rule = name_to_rule.begin(); a_rule != name_to_rule.end(); a_rule++)
    delete a_rule->second;

  return 0;
}
