# yagg::Grammar, based on Parse::Yapp::Grammar by Francois Desarmenien ((c) Copyright 1998-2001 Francois Desarmenien,
# all rights reserved; see Parse::Yapp for use and distribution rights)

package yagg::Grammar;

use 5.008001;
use strict;
use warnings;

use Carp;
use Parse::Yapp::Options;
use yagg::NonterminalParser;

our @ISA = qw( Parse::Yapp::Options );

#-----------------------------------------------------------------------------------------------------------------------

sub new
{
  my $class = shift;

  my $self = $class->SUPER::new(@_);

  croak 'No input grammar' unless defined $self->Option('input');

  my $parser = yagg::NonterminalParser->new;
  my $values = $parser->Parse($self->Option('input'));

  $self->{'GRAMMAR'} = _ReduceGrammar($values);

  $class = ref $class if ref $class;

  return bless($self, $class);
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns a bit vector of the rules that derive a string of terminals, and a hash of the nonterminals that do
sub _UsefulRules
{
  my ($rules, $nterm) = @_;

  my $ufrules = pack('b' . @$rules);
  my $ufnterm = {};

  # The start rule is always useful
  vec($ufrules, 0, 1) = 1;

RULE:
  foreach my $ruleno (1 .. $#$rules)
  {
    foreach my $sym (@{$rules->[$ruleno][1]})
    {
      next RULE if exists $nterm->{$sym};
    }

    vec($ufrules, $ruleno, 1) = 1;
    $ufnterm->{$rules->[$ruleno][0]}++;
  }

  my $done;

  do
  {
    $done = 1;

  RULE:
    foreach my $ruleno (grep { vec($ufrules, $_, 1) == 0 } 1 .. $#$rules)
    {
      foreach my $sym (@{$rules->[$ruleno][1]})
      {
        next RULE if exists $nterm->{$sym} && !exists $ufnterm->{$sym};
      }

      vec($ufrules, $ruleno, 1) = 1;

      unless (exists $ufnterm->{$rules->[$ruleno][0]})
      {
        $done = 0;
        $ufnterm->{$rules->[$ruleno][0]}++;
      }
    }
  } until ($done);

  return ($ufrules, $ufnterm);
}

#-----------------------------------------------------------------------------------------------------------------------

# Returns a hash of the symbols reachable from the start rule and the other start symbols, through useful rules
sub _Reachable
{
  my ($rules, $nterm, $term, $ufrules, $ufnterm, $other_starts) = @_;

  my $reachable = {'$start' => 1};
  my @fifo = (0);

  foreach my $other (@{$other_starts || []})
  {
    $reachable->{$other}++;
    push @fifo, grep { vec($ufrules, $_, 1) } @{$nterm->{$other}};
  }

  while (@fifo)
  {
    my $ruleno = shift @fifo;

    foreach my $sym (@{$rules->[$ruleno][1]})
    {
      if (exists $term->{$sym})
      {
        $reachable->{$sym}++;
        next;
      }

      next if !exists $ufnterm->{$sym} || exists $reachable->{$sym};

      $reachable->{$sym}++;
      push @fifo, grep { vec($ufrules, $_, 1) } @{$nterm->{$sym}};
    }
  }

  return $reachable;
}

#-----------------------------------------------------------------------------------------------------------------------

# Adds the nonterminals that derive the empty string to the $nullable hash
sub _SetNullable
{
  my ($rules, $term, $nullable) = @_;

  # The rules that could be nullable: those with no terminals
  my @nrules;

RULE:
  foreach my $rule (@$rules)
  {
    my ($lhs, $rhs) = @$rule;

    next if exists $nullable->{$lhs};

    foreach my $sym (@$rhs)
    {
      next RULE if exists $term->{$sym};
    }

    push @nrules, [$lhs, $rhs];
  }

  my $done;

  do
  {
    $done = 1;

  RULE:
    foreach my $rule (@nrules)
    {
      my ($lhs, $rhs) = @$rule;

      next if exists $nullable->{$lhs};

      foreach my $sym (@$rhs)
      {
        next RULE unless exists $nullable->{$sym};
      }

      $done = 0;
      $nullable->{$lhs}++;
    }
  } until ($done);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Removes the useless and unreachable symbols and rules from the parser's grammar, recording them in UUTERM, UUNTERM and
# UURULES, and computes the nullable nonterminals
sub _ReduceGrammar
{
  my ($values) = @_;

  my $grammar = {
    'HEAD' => $values->{'HEAD'},
    'TAIL' => $values->{'TAIL'},
    'EXPECT' => $values->{'EXPECT'},
    'TYPES' => $values->{'TYPES'},
    'UNION' => $values->{'UNION'},
    'VALUE_TYPE' => $values->{'VALUE_TYPE'},
    'OTHER_STARTS' => $values->{'OTHER_STARTS'},
    'TERMINAL_VALUES' => $values->{'TERMINAL_VALUES'},
    'ALIASES' => $values->{'ALIASES'},
  };
  my ($rules, $nterm, $term) = @$values{'RULES', 'NTERM', 'TERM'};

  my ($ufrules, $ufnterm) = _UsefulRules($rules, $nterm);

  die "*Fatal* Start symbol $values->{'START'} derives nothing, at eof\n" unless exists $ufnterm->{$values->{'START'}};

  # Other %start symbols are kept, so that generate can start from them
  my @other_starts = @{$values->{'OTHER_STARTS'} || []};

  foreach my $other (@other_starts)
  {
    die "*Fatal* Start symbol $other derives nothing, at eof\n" unless exists $ufnterm->{$other};
  }

  my $reachable = _Reachable($rules, $nterm, $term, $ufrules, $ufnterm, \@other_starts);

  $grammar->{'TERM'}{chr(0)} = undef;

  foreach my $sym (keys %$term)
  {
    if (exists $reachable->{$sym} || exists $values->{'PREC'}{$sym})
    {
      $grammar->{'TERM'}{$sym} = defined $term->{$sym}[0] ? $term->{$sym} : undef;
      next;
    }

    push @{$grammar->{'UUTERM'}}, [$sym, $values->{'SYMS'}{$sym}];
  }

  $grammar->{'NTERM'}{'$start'} = [];

  foreach my $sym (keys %$nterm)
  {
    if (exists $reachable->{$sym})
    {
      $grammar->{'NULLABLE'}{$sym}++ if exists $values->{'NULL'}{$sym};
      $grammar->{'NTERM'}{$sym} = [];
      next;
    }

    push @{$grammar->{'UUNTERM'}}, [$sym, $values->{'SYMS'}{$sym}];
  }

  foreach my $ruleno (0 .. $#$rules)
  {
    my $rule = $rules->[$ruleno];

    if (vec($ufrules, $ruleno, 1) && exists $grammar->{'NTERM'}{$rule->[0]})
    {
      push @{$grammar->{'RULES'}}, $rule;
      push @{$grammar->{'NTERM'}{$rule->[0]}}, $#{$grammar->{'RULES'}};
      next;
    }

    my $tempref = [@{$rule}[0, 1]];
    bless($tempref, $1) if ref($rule) =~ /^(GENERATOR|EQUIVALENCE)$/;

    push @{$grammar->{'UURULES'}}, $tempref;
  }

  _SetNullable(@$grammar{'RULES', 'TERM', 'NULLABLE'});

  return $grammar;
}

1;

__END__

=head1 NAME

yagg::Grammar - An internal grammar class

=over 4

=item new()

Parses the grammar text given as the C<input> option and reduces it. The result is in C<< $grammar->{'GRAMMAR'} >>.

=back

=cut
