use strict;
use warnings;
use feature 'state';

package LockFlag;

use parent 'Exporter::Tiny';
use Class::Enumeration::Builder
  { counter => sub { state $i = 1; ( $i <<= 1 ) >> 1 }, prefix => 'LOCK_', export => 1 },
  qw( SH EX NB UN );

1
