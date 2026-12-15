#include "model/nonterminal_rules/[[[$rule_file_name{$nonterminal}]]].h"
[[[
  my %rules;
  foreach my $production (@productions)
  {
    # A mid-rule action reads the symbols before it in the enclosing rule
    foreach my $rule (@{$production->{'rules'}}, @{$production->{'previous symbols'} || []})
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
      $OUT .= qq{#include "model/terminal_rules/$rule_file_name{$rule}.h"\n};
    }
    else
    {
      $OUT .= qq{#include "model/nonterminal_rules/$rule_file_name{$rule}.h"\n};
    }
  }
]]]
using namespace std;
[[[
foreach my $i (1 .. @productions)
{
  my $production = $productions[$i - 1];

  next unless $production->{'has class'};

  $OUT .= <<EOF;

//----------------------------------------------------------------------------------------------------------------------

class yagg_${nonterminal}::action_$i : public $production->{'type'}
{
protected:
EOF

  my @members;

  if (defined $production->{'action code'})
  {
    my $code = "  void Do_Action()\n  {\n";

    $code .= "    $return_type old_dollar_dollar = dollar_dollar;\n"
      if defined $nonpointer_return_type;

    $code .= $production->{'action code'} . "\n";

    $code .= "\n    if (dollar_dollar != old_dollar_dollar)\n" . "      delete old_dollar_dollar;\n"
      if defined $nonpointer_return_type;

    push @members, "$code  }\n";
  }

  push @members, "  void Undo_Action()\n  {\n$production->{'unaction code'}\n  }\n"
    if defined $production->{'unaction code'};

  # Checkpointing with fork() for actions with side effects
  push @members, <<EOF if $production->{'needs fork'};
  const bool Needs_Fork() const
  {
    return true;
  }

  const unsigned int Production_Index() const
  {
    return $production->{'production index'};
  }

  const char *Production_Description() const
  {
    return "$production->{'description'}";
  }
EOF

  $OUT .= join("\n", @members) . "};\n";
}
]]]
//----------------------------------------------------------------------------------------------------------------------

[[[
# The types of each production's rules, one production after another
my @rules = map { @{$_->{'rules'}} } @productions;

if (@rules)
{
  $OUT .= "const Rule_Type *const yagg_${nonterminal}::rules[] = {\n";
  foreach my $production (@productions)
  {
    next unless @{$production->{'rules'}};
    local $" = ', ';
    $OUT .= "  @{[map { \"&yagg_${_}::type\" } @{$production->{'rules'}}]},\n";
  }
  $OUT .= "};\n";
}

'';
]]]
const Production_Info yagg_[[[$nonterminal]]]::productions[] = {
[[[
my $offset = 0;

foreach my $i (1 .. @productions)
{
  my $production = $productions[$i - 1];
  my $exact = $production->{'length constraint'} =~ /^=/ ? 'true' : 'false';
  my ($number) = $production->{'length constraint'} =~ /(\d+)/;
  my $type = $production->{'has class'} ? "yagg_${nonterminal}::action_$i" : $production->{'type'};
  my $count = @{$production->{'rules'}};
  my $rules = $count ? "rules + $offset, $count" : 'nullptr, 0';
  $offset += $count;

  $OUT .= "  {$exact, $number, &Create_Production<$type>, $rules},\n";
}
]]]};

//----------------------------------------------------------------------------------------------------------------------

yagg_[[[$nonterminal]]]::yagg_[[[$nonterminal]]]() : [[[$base_class]]](productions, [[[scalar @productions]]], &Symbol)
{
}

//----------------------------------------------------------------------------------------------------------------------

const Forest_Symbol &yagg_[[[$nonterminal]]]::Symbol()
{
  static Forest_Symbol *symbol = nullptr;
  static bool adding = false;

  return Find_Symbol(symbol, adding, typeid(yagg_[[[$nonterminal]]]), productions, [[[scalar @productions]]]);
}

//----------------------------------------------------------------------------------------------------------------------

const Rule_Type yagg_[[[$nonterminal]]]::type = {&Create_Rule<yagg_[[[$nonterminal]]]>, &Symbol};
