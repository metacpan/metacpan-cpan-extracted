package Perlier::Formatter;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

# Turns a tree-sitter-perl syntax tree into a Perlier::Doc. Every rule
# (in the Perlier::Format:: roles) only decides *where* a layout may
# break; whether it does is up to Perlier::Printer.
#
# Same code, same output: nodes without a rule of their own are printed
# token by token, spaced by the kinds of the tokens, never by the source
# (generic printing). Only what cannot be formatted safely (parse errors,
# some heredocs and comments) keeps the original text of its statement.

use B ();
use Perlier::Doc qw(hardline);
use Perlier::Format::Statements ();
use Perlier::Format::Generic ();
use Perlier::Format::Literal ();
use Perlier::Format::Call ();
use Perlier::Format::Binary ();
use Perlier::Format::List ();
use Perlier::Format::BareList ();
use Perlier::Format::Postfix ();
use Perlier::Format::Control ();

# The rules for kinds of nodes, by topic. Their own subs become the
# formatter's methods; what they import (doc constructors, node helpers,
# Exporter's import) does not, as it would through @ISA.
my @ROLES = qw(
  Perlier::Format::Statements Perlier::Format::Generic Perlier::Format::Literal
  Perlier::Format::Call Perlier::Format::Binary Perlier::Format::List
  Perlier::Format::BareList Perlier::Format::Postfix Perlier::Format::Control
);
my %PER_ROLE = map { $_ => 1 } qw(printers comment_aware);

for my $role (@ROLES) {
  no strict 'refs';
  for my $name (sort keys %{"${role}::"}) {
    next if $PER_ROLE{$name} || !defined &{"${role}::$name"};
    my $cv = B::svref_2object(\&{"${role}::$name"});
    next if $cv->CvFLAGS & B::CVf_CONST() || $cv->GV->STASH->NAME ne $role;
    die "$name: a method of two roles\n" if defined &{"${\__PACKAGE__}::$name"};
    *{"${\__PACKAGE__}::$name"} = \&{"${role}::$name"};
  }
}

# keep: the statements to leave as written, by Perlier::Format::Node::key.
sub new($class, %opt) {
  return bless {
    src => $opt{src},
    keep => $opt{keep} // {},
    verbatim => [],
  }, $class;
}

# The end of the file, as written: the lines after __END__ or __DATA__,
# which perl reads as data, or POD that ends the file
sub tail($self) {
  return $self->{tail};
}

# Regions left as written, for the report: [reason, first row, last row].
sub verbatim_regions($self) {
  my %seen;
  return grep { !$seen{join ',', @$_}++ } @{$self->{verbatim}};
}

sub format_tree($self, $root) {
  $self->{heredocs} //= Perlier::Format::Statements::heredoc_positions($root);
  my $doc = eval {
    my $body = $self->statements($root);
    [$body, defined $self->{tail} ? () : hardline()];
  };
  return $doc if $doc;
  my $err = $@;
  die $err if ref $err ne 'HASH';
  # Not even the statements of the file could be told apart.
  $self->{verbatim} = [[$err->{unformattable}, 1, $root->end_row + 1]];
  delete $self->{tail};
  return $self->{src};
}

# Some of the statements of $list (the file or a block), from its children
# @$kids on, as statements() prints them; undef if they cannot be told
# apart. $root is the tree's.
sub format_statements($self, $root, $list, $kids) {
  $self->{heredocs} //= Perlier::Format::Statements::heredoc_positions($root);
  my $doc = eval { $self->statements($list, kids => $kids) };
  return $doc if $doc;
  die $@ if ref $@ ne 'HASH';
  return undef;
}

# --- dispatch -------------------------------------------------------------

# Rules of their own; generic printing for the other types, by the
# spacing it has for each
my (%PRINTER, %COMMENT_AWARE);
for my $role (grep { $_ ne 'Perlier::Format::Generic' } @ROLES) {
  my %printers = $role->can('printers')->();
  for my $type (sort keys %printers) {
    die "$type: printed by two roles\n" if $PRINTER{$type};
    $PRINTER{$type} = $printers{$type};
  }
  $COMMENT_AWARE{$_} = 1 for $role->can('comment_aware')->();
}
my %GENERIC = Perlier::Format::Generic::printers();
$PRINTER{$_} //= $GENERIC{$_} for keys %GENERIC;

# Alternative layouts format the same node again (a hugged last item, a
# list below its head): each node's doc is made once. Docs are values, so
# sharing them is safe; a refusal (die) is not cached and recurs.
sub fmt($self, $n) {
  return $n->text if !$n->is_named;
  my $key = $n->start_char . ':' . $n->end_char . ':' . $n->type;
  return $self->{memo}{$key} //= $self->_fmt($n);
}

sub _fmt($self, $n) {
  my $type = $n->type;
  if ($type eq 'pod' || $type eq 'heredoc_content' || $type eq 'data_section') {
    die { unformattable => "$type inside an expression" };
  }
  return $self->leaf_text($n)
    if $Perlier::Format::Literal::VERBATIM{$type} || !$n->child_count;
  # Some nodes own text outside their children (-bareword): keep whole.
  return $self->leaf_text($n) if !$n->children_cover;
  my $printer = $PRINTER{$type} // die { unformattable => "no rule for $type" };
  # Any other node with a comment as a direct child is printed generically,
  # which keeps the comment where it was relative to its neighbours
  $printer = \&Perlier::Format::Generic::generic
    if !$COMMENT_AWARE{$type} && grep { $_->type eq 'comment' } $n->child_nodes;
  return $printer->($self, $n);
}

# Types with a rule: their own, generic printing, or as written
sub has_printer($type) {
  return !!($PRINTER{$type} || $Perlier::Format::Literal::VERBATIM{$type});
}

1;
