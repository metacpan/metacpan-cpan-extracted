#include <iostream>
#include <sstream>
#include <map>
#include <string>
#include <vector>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include "generator/checkpoint/checkpoint.h"
#include "generator/sampler/sampler.h"
#include <random>
#include <ctime>
#include <climits>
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
map<string, const Forest_Symbol*> name_to_symbol;

// Whether to report the random seed: when it wasn't given with -S
bool s_report_seed = false;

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

void Delete_Rules()
{
  map<string, Rule*>::iterator a_rule;
  for (a_rule = name_to_rule.begin(); a_rule != name_to_rule.end(); a_rule++)
    delete a_rule->second;
}

// ---------------------------------------------------------------------------

void Generate(Rule *in_root, unsigned int in_length,
              unsigned long in_maximum_strings)
{
  cout << "Initializing grammar..." << endl;

  Rule::Set_Requested_Length(in_length);

  in_root->Initialize(in_length);

  cout << "Generating strings..." << endl;

  // Counted in memory shared with any forked processes
  unsigned long strings_printed = 0;

  while((in_maximum_strings == 0 || strings_printed < in_maximum_strings) &&
        in_root->Check_For_String())
  {
#ifdef SHORT_RULE_TRACE
    Print_Strings(cerr,in_root);
#endif // SHORT_RULE_TRACE
    Print_Strings(cout,in_root);
    strings_printed = Checkpoint::Count_String();
  }

  // When -n stops the search early (in a grammar that can't be sampled),
  // this may be a forked process. End them all.
  if (in_maximum_strings != 0 && strings_printed >= in_maximum_strings)
    Checkpoint::Finish_Early();
}

// ---------------------------------------------------------------------------

// Print in_count strings of the length chosen uniformly at random from all of
// the strings of the rules, or all of them if there are fewer. See
// generator/sampler/sampler.h. With several rules, the %start symbols, they
// are sampled as one set, and each string is headed by its rule's name when
// it changes. False, with nothing printed, if the grammar can't be sampled
// at the length: then out_reason says why. A length with more than 2^128
// derivations needs GMP: without it, this exits with an error.

template <typename Number>
bool Sample_With(const vector<string> &in_names, unsigned int in_length,
                 unsigned long in_count, unsigned long long in_seed,
                 bool &out_too_many)
{
  // Each rule's derivations are numbered after those of the rules before it
  vector<Number> counts;
  Number total = 0;
  bool overflowed = false;
  for (unsigned int i = 0; i < in_names.size(); i++)
  {
    counts.push_back(Sampler_Of<Number>::Count(*name_to_symbol[in_names[i]], in_length));

    if (total + counts.back() < total)
      overflowed = true;
    total += counts.back();
  }

  out_too_many = overflowed || Sampler_Of<Number>::Overflowed();
  if (out_too_many)
    return false;

  cout << "Initializing grammar..." << endl;

  Rule::Set_Requested_Length(in_length);

  const Sample_Permutation<Number> permutation(total, in_seed);

  cout << "Generating strings..." << endl;

  // The rule whose name heads the strings printed last
  unsigned int heading = in_names.size();

  // The strings printed are counted in memory shared with any forked
  // processes
  Number tried = 0;
  while (tried < total && Checkpoint::Strings_Printed() < in_count)
  {
    Number index = permutation(tried);
    tried++;

    unsigned int rule = 0;
    while (index >= counts[rule])
      index -= counts[rule++];

    Sample_Node *derivation =
      Sampler_Of<Number>::Unrank(*name_to_symbol[in_names[rule]], in_length, index);
    Rule *root = name_to_rule[in_names[rule]];

    // Every rule offers only its part of the derivation, so the search finds
    // its string if the actions accept it, and nothing otherwise. Either way
    // it ends with every action undone.
    root->Set_Sample(derivation);
    root->Initialize(in_length);

    const unsigned long printed = Checkpoint::Strings_Printed();

    while (root->Check_For_String())
    {
      // A forked action prints it in another process, so this one learns
      // that it was printed from the count
      if (in_names.size() > 1 && rule != heading)
        cout << "Start symbol " << in_names[rule] << ":" << endl;
      Print_Strings(cout, root);
      Checkpoint::Count_String();
    }

    if (Checkpoint::Strings_Printed() != printed)
      heading = rule;

    delete derivation;
  }

  // Say which seed was chosen, so that the same strings can be printed
  // again with -S
  if (s_report_seed)
  {
    cout.flush();
    cerr << "Chose " << Checkpoint::Strings_Printed() << " strings at " <<
      "random with seed " << in_seed << " (-S), trying " << To_String(tried) <<
      " of " << To_String(total) << " derivations" << endl;
  }

  return true;
}

// ---------------------------------------------------------------------------

bool Sample(const vector<string> &in_names, unsigned int in_length,
            unsigned long in_count, unsigned long long in_seed,
            string &out_reason)
{
  if (Sampler::s_unsupported != NULL)
  {
    out_reason = Sampler::s_unsupported;
    return false;
  }

  // 128-bit counts are faster, so GMP is only for lengths that need it
  bool too_many = false;
  if (Sample_With<Sample_Count_128>(in_names, in_length, in_count, in_seed,
        too_many))
    return true;

#ifdef YAGG_GMP
  if (Sample_With<mpz_class>(in_names, in_length, in_count, in_seed,
        too_many))
    return true;
#endif

  cout.flush();
  cerr << "Can't choose strings at random: there are more than 2^128 " <<
    "derivations at length " << in_length << ", and this generator was " <<
    "built without GMP. Install GMP (libgmp-dev, gmp-devel, or brew " <<
    "install gmp) and build it again." << endl;
  exit(1);
}

// ---------------------------------------------------------------------------

// Why the strings can't be chosen at random, and what is printed instead:
// the first in_count of them (of each start symbol, with several), or with
// -R all of them in order
void Report_Fallback(const string &in_reason, unsigned long in_count,
                     bool in_several_starts)
{
  cerr << "Can't choose strings at random (" << in_reason << "), so " <<
    "printing ";
  if (in_count == 0)
    cerr << "them in order";
  else
    cerr << "the first " << in_count <<
      (in_several_starts ? " of each start symbol" : "");
  cerr << " instead" << endl;
}

// ---------------------------------------------------------------------------

// Print the strings of the rule at the length: all of them, or with -n that
// many chosen at random, or with -R all of them in a random order. A grammar
// that can't be sampled prints them in the search's order instead.

void Produce(const string &in_name, unsigned int in_length,
             unsigned long in_count, bool in_shuffle,
             unsigned long long in_seed)
{
  if (in_count != 0 || in_shuffle)
  {
    string reason;
    if (Sample(vector<string>(1, in_name), in_length,
          in_count != 0 ? in_count : ULONG_MAX, in_seed, reason))
      return;

    Report_Fallback(reason, in_count, false);
  }

  Generate(name_to_rule[in_name], in_length, in_count);
}

// ---------------------------------------------------------------------------

int main(int argc, char *argv[])
{
  // -n <count> prints that many strings chosen uniformly at random, instead
  // of all of them, -R prints all of them in a random order, and -S <seed>
  // makes the choice repeatable
  unsigned long maximum_strings = 0;
  bool shuffle = false;
  unsigned long long seed = 0;
  bool seed_given = false;

  while ((argc >= 2 && string(argv[1]) == "-R") ||
         (argc >= 3 && (string(argv[1]) == "-n" || string(argv[1]) == "-S")))
  {
    const string option(argv[1]);

    if (option == "-R")
    {
      shuffle = true;
      argc--;
      argv++;
      continue;
    }

    istringstream value_string(argv[2]);

    if (option == "-S")
    {
      if (!(value_string >> seed))
      {
        cerr << "The -S option needs a number\n";
        return 1;
      }

      seed_given = true;
    }
    else if (!(value_string >> maximum_strings) || maximum_strings == 0)
    {
      cerr << "The -n option needs a positive number of strings\n";
      return 1;
    }

    argc -= 2;
    argv += 2;
  }

  if (argc != 2 && argc != 3)
  {
    cerr << "Usage: generate [-n count | -R] [-S seed] [rule name] " <<
      "<length>\n";
    return 1;
  }

  if (!seed_given)
  {
    s_report_seed = true;

    random_device device;
    seed = ((unsigned long long)device() << 32) ^ device() ^
      (unsigned long long)time(NULL);
  }


[[[
foreach my $rule (@{$grammar->{'NONTERMINALS'}})
{
  $OUT .= qq{  name_to_rule["$rule"] = new yagg_${rule}();\n};
}
foreach my $rule (@{$grammar->{'TERMINALS'}})
{
  $OUT .= qq{  name_to_rule["$rule"] = new yagg_${rule}();\n};
}

foreach my $rule (@{$grammar->{'NONTERMINALS'}})
{
  $OUT .= qq{  name_to_symbol["$rule"] = &yagg_${rule}::Symbol();\n};
}

foreach my $rule (@{$grammar->{'TERMINALS'}})
{
  $OUT .= qq{  name_to_symbol["$rule"] = &Terminal_Symbol<yagg_${rule}>();\n};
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
  // The %start symbols. With no rule name, generate prints the strings of
  // each in turn.
  vector<string> start_rules;
[[[
foreach my $rule ($starting_rule, @{$grammar->{'OTHER_STARTS'} || []})
{
  $OUT .= qq{  start_rules.push_back("$rule");\n};
}
]]]
  unsigned int allowed_length;
  bool all_starts = false;

  if (argc == 2)
  {
    chosen_rule = start_rules[0];
    all_starts = start_rules.size() > 1;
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

  if (name_to_rule.find(chosen_rule) == name_to_rule.end())
  {
    cerr << "Unknown rule \"" << chosen_rule << "\". Rules are:";
    map<string, Rule*>::iterator a_rule;
    for (a_rule = name_to_rule.begin(); a_rule != name_to_rule.end(); a_rule++)
      cerr << " " << a_rule->first;
    cerr << endl;

    Delete_Rules();
    return 1;
  }

  // With several start symbols, the length has to suit at least one
  unsigned int minimum_length = name_to_minimum_length[chosen_rule];
  if (all_starts)
    for (unsigned int i = 0; i < start_rules.size(); i++)
      if (name_to_minimum_length[start_rules[i]] < minimum_length)
        minimum_length = name_to_minimum_length[start_rules[i]];

  if (allowed_length < minimum_length)
  {
    cerr << "You must provide a number greater than or equal to " <<
      minimum_length << endl;

    Delete_Rules();
    return 1;
  }

  if (!all_starts)
  {
    // Look the rule up once: a map lookup with a string key for every string
    // took about a quarter of the time for hexadecimal.yg
    Produce(chosen_rule, allowed_length, maximum_strings, shuffle, seed);

    Delete_Rules();
    return 0;
  }

  // With -n or -R, the strings of all the start symbols are sampled as one
  // set
  if (maximum_strings != 0 || shuffle)
  {
    string reason;
    if (Sample(start_rules, allowed_length,
          maximum_strings != 0 ? maximum_strings : ULONG_MAX, seed, reason))
    {
      Delete_Rules();
      return 0;
    }

    Report_Fallback(reason, maximum_strings, true);
  }

  // Each start symbol is generated in its own process, so that rules and
  // checkpoint forks begin afresh, and -n (when the grammar can't be
  // sampled) counts the strings of each. The child handles Ctrl-C and
  // reports; this process waits for it.
  signal(SIGINT, SIG_IGN);

  int status = 0;

  for (unsigned int i = 0; i < start_rules.size() && status == 0; i++)
  {
    cout << "Start symbol " << start_rules[i] << ":" << endl;

    if (allowed_length < name_to_minimum_length[start_rules[i]])
    {
      cout.flush();
      cerr << "No strings of length " << allowed_length << " from " <<
        start_rules[i] << " (shortest is " <<
        name_to_minimum_length[start_rules[i]] << ")" << endl;
      continue;
    }

    cout.flush();
    fflush(NULL);

    pid_t pid = fork();

    if (pid < 0)
    {
      perror("yagg generator: fork failed");
      status = 1;
      break;
    }

    if (pid == 0)
    {
      signal(SIGINT, SIG_DFL);
      Generate(name_to_rule[start_rules[i]], allowed_length, maximum_strings);

      if (Checkpoint::Strings_Printed() == 0)
      {
        cout.flush();
        cerr << "No strings of length " << allowed_length << " from " <<
          start_rules[i] << endl;
      }

      Delete_Rules();
      exit(0);
    }

    int child_status;
    while (waitpid(pid, &child_status, 0) < 0)
    {
      if (errno != EINTR)
      {
        perror("yagg generator: waitpid failed");
        child_status = 1 << 8;
        break;
      }
    }

    if (WIFEXITED(child_status))
      status = WEXITSTATUS(child_status);
    else
      status = 128 + WTERMSIG(child_status);
  }

  Delete_Rules();
  return status;
}
