use 5.010;
use strict;
use warnings;
use ExtUtils::Configure;

# Another extension that calls Crypt::Symmetric::Primitives from C, as a
# stranger would write one: it finds symprim_abi.h through ExtUtils::Configure
# and is told nothing else. t/60-abi.t builds it and loads it. It is never
# installed, and it has no module file: the test loads what is built here by
# its name.
WriteMakefile(
    NAME    => 'SymprimConsumer',
    VERSION => '0.01',
    uses    => [ { name => 'Crypt::Symmetric::Primitives', version => '0.01', header => 'symprim_abi.h' } ],
);
