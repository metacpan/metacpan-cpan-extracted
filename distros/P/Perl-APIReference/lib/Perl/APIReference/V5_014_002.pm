package Perl::APIReference::V5_014_002;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.014002'),
    perl_version => '5.014002',
  } => $class);
}

1;
