use strict;
use warnings;

package SpanKind;

use Class::Enumeration::Builder
  { import => 1 },
  qw( CLIENT SERVER PRODUCER CONSUMER INTERNAL );

1
