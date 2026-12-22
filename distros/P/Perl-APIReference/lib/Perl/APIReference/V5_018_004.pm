package Perl::APIReference::V5_018_004;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.018004'),
    perl_version => '5.018004',
  } => $class);
}

1;
