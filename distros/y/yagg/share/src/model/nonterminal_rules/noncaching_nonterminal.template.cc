#include "model/nonterminal_rules/[[[$nonterminal]]].h"
#include <cassert>

[[[

  my %rules;
  foreach my $production (@productions)
  {
    # A mid-rule action reads the symbols before it in the enclosing rule
    foreach my $rule (@{$production->{'rules'}},
                      @{$production->{'previous symbols'} || []})
    {
      $rules{$rule} = 1;
    }
  }

  # Sort so that output files can more easily be compared
  foreach my $rule (sort keys %rules)
  {
    next if $rule eq $nonterminal;

    if (grep { $_ eq $rule } @{$grammar->{'TERMINALS'}})
    {
      $OUT .= qq{#include "model/terminal_rules/$rule.h"\n};
    }
    else
    {
      $OUT .= qq{#include "model/nonterminal_rules/$rule.h"\n};
    }
  }
]]]
#include <list>

using namespace std;

[[[
foreach my $i (1..$#productions+1)
{
    $OUT .=<<EOF;

// ---------------------------------------------------------------------------

class yagg_${nonterminal}::match_$i : public Rule_List
{
  friend class yagg_${nonterminal};
EOF

    # A production that passes on $1 as its value (the default $$ = $1)
    # has no $$ of its own
    my $has_dollar_dollar = defined $return_type &&
      !defined $productions[$i-1]{'default value'};

    $OUT .= "\n  $return_type dollar_dollar;\n"
      if $has_dollar_dollar;

    # -----------------------------------------------------------
    # Constructor

    $OUT .=<<EOF;

  match_$i()
  {
EOF

    $OUT .= "    m_production_number = " . ($i-1) . ";\n";

    $OUT .= "    dollar_dollar = new $nonpointer_return_type;\n\n"
      if defined $nonpointer_return_type && $has_dollar_dollar;

    foreach my $rule (@{$productions[$i-1]{'rules'}})
    {
      $OUT .= "    push_back(new yagg_${rule});\n";
    }

    $OUT .=<<EOF;
  }
EOF

    # -----------------------------------------------------------
    # Destructor

    if (defined $nonpointer_return_type && $has_dollar_dollar)
    {
      $OUT .=<<EOF;

  ~match_$i()
  {
    delete dollar_dollar;
  }
EOF
    }

    # -----------------------------------------------------------
    # Do_Action

    if(defined $productions[$i-1]{'action code'})
    {
      $OUT .=<<EOF;

  void Do_Action()
  {
EOF

      $OUT .= "    $return_type old_dollar_dollar = dollar_dollar;\n"
        if defined $nonpointer_return_type;

      $OUT .= $productions[$i-1]{'action code'} . "\n";

      $OUT .= "\n    if (dollar_dollar != old_dollar_dollar)\n" .
              "      delete old_dollar_dollar;\n"
        if defined $nonpointer_return_type;

      $OUT .=<<EOF;
  }
EOF
    }

    # -----------------------------------------------------------
    # Undo_Action

    if(defined $productions[$i-1]{'unaction code'})
    {
      $OUT .=<<EOF;

  void Undo_Action()
  {
$productions[$i-1]{'unaction code'}
  }
EOF
    }

    # -----------------------------------------------------------
    # Checkpointing with fork() for actions with side effects

    if ($productions[$i-1]{'needs fork'})
    {
      $OUT .=<<EOF;

  const bool Needs_Fork() const
  {
    return true;
  }

  const unsigned int Production_Index() const
  {
    return $productions[$i-1]{'production index'};
  }

  const char* Production_Description() const
  {
    return "$productions[$i-1]{'description'}";
  }
EOF
    }

    # -----------------------------------------------------------
    # Get_Value

    if (defined $return_type)
    {
      # The default action $$ = $1 of a production without an action block
      my $value = defined $productions[$i-1]{'default value'} ?
        $productions[$i-1]{'default value'} : 'dollar_dollar';

      $OUT .=<<EOF;

  const $return_type Get_Value() const
  {
    return $value;
  }
EOF
    }
    $OUT .=<<EOF;

};
EOF
}
]]]
// ---------------------------------------------------------------------------

yagg_[[[$nonterminal]]]::yagg_[[[$nonterminal]]]() : Nonterminal_Rule()
{
[[[
  foreach my $i (1..$#productions+1)
  {
    $OUT .= "  m_$i = NULL;\n";
  }
]]]}

// ---------------------------------------------------------------------------

yagg_[[[$nonterminal]]]::~yagg_[[[$nonterminal]]]()
{
[[[
  foreach my $i (1..$#productions+1)
  {
    $OUT .= <<EOF;
  if (m_$i != NULL)
    delete m_$i;
EOF
  }
]]]}

// ---------------------------------------------------------------------------

void yagg_[[[$nonterminal]]]::Initialize(const unsigned int in_allowed_length, const Rule *in_previous_rule)
{
  m_rule_lists.clear();
[[[
  foreach my $i (1..$#productions+1)
  {
    my $operator = $productions[$i-1]{'length constraint'} =~ /^=/ ? '==' : '>=';
    my ($number) = $productions[$i-1]{'length constraint'} =~ /(\d+)/;

    $OUT .=<<"EOF";

#ifndef DISABLE_PRODUCTION_LENGTH_OPTIMIZATION
  if (in_allowed_length $operator $number)
#endif // DISABLE_PRODUCTION_LENGTH_OPTIMIZATION
  {
    if (m_$i == NULL)
      m_$i = new match_$i;

    m_rule_lists.push_back(m_$i);
  }
EOF
  }

  $OUT .= "\n  Nonterminal_Rule::Initialize(in_allowed_length, in_previous_rule);\n";
  $OUT .= "}\n";

  if (defined $return_type)
  {
    $OUT .=<<EOF;

// ---------------------------------------------------------------------------

const $return_type yagg_${nonterminal}::Get_Value()
EOF
    $OUT .= "{\n";
    $OUT .=<<EOF;
  Set_Accessed(true);

  // The current rule list is one of the m_i. Comparing pointers finds it
  // much faster than dynamic_cast, which took a quarter of the run time of
  // grammars whose actions read values.
  const Rule_List *current_rule_list = *m_current_rule_list;

EOF

    foreach my $i (1..$#productions+1)
    {
      $OUT .=<<EOF;
  if (current_rule_list == m_$i)
    return m_$i->Get_Value();

EOF
    }

    $OUT .= "  assert(false);\n\n";

    if (defined $nonpointer_return_type)
    {
      $OUT .= "  return new $nonpointer_return_type();\n";
    }
    else
    {
      $OUT .= "  return $return_type();\n";
    }

    $OUT .= "}\n";
  }

  chomp $OUT;
]]]
[[[
if (defined $forest_code)
{
  $OUT .= "\n// ---------------------------------------------------------------------------\n\n";
  $OUT .= $forest_code;
}
]]]
