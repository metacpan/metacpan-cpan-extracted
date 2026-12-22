package Perl::APIReference::V5_022_001;
use strict;
use warnings;
use parent 'Perl::APIReference';
use Perl::APIReference::Data ();

sub new {
  my $class = shift;
  return bless({
    'index'      => Perl::APIReference::Data::index_for_version('5.022001'),
    perl_version => '5.022001',
  } => $class);
}

1;
