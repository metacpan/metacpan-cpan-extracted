package Perl::APIReference::V5_022_004;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.022004'),
    perl_version => '5.022004',
  } => $class);
}

1;
