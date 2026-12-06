use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();

sub args { return ExtUtils::Configure::arguments(NAME => 'Some::Dist', @_) }

{
    my $got = args(VERSION_FROM => 'lib/Some/Dist.pm');
    is($got->{macro}{TARFLAGS}, '--format=ustar -c -v -f', 'TARFLAGS is the ustar line');
    is_deeply($got->{dist}, { COMPRESS => 'gzip -9f', SUFFIX => 'gz' }, 'dist is gzip');
    is($got->{ABSTRACT_FROM}, 'lib/Some/Dist.pm', 'ABSTRACT_FROM is the version file');
}

{
    my %macro = (INST_DYNAMIC_LIB => 'x', TARFLAGS => 'cvf');
    my $got = args(macro => \%macro);
    is($got->{macro}{INST_DYNAMIC_LIB}, 'x', 'a macro the file gave keeps its other keys');
    is($got->{macro}{TARFLAGS}, '--format=ustar -c -v -f', 'and gains TARFLAGS');
    is($macro{TARFLAGS}, 'cvf', 'the hash that was given is not written to');
}

{
    my $got = args(dist => { COMPRESS => 'bzip2', SUFFIX => 'bz2' });
    is_deeply($got->{dist}, { COMPRESS => 'bzip2', SUFFIX => 'bz2' }, 'a dist the file gave is left');
}

ok(!exists args(VERSION_FROM => 'a.pm', ABSTRACT => 'words')->{ABSTRACT_FROM},
    'an ABSTRACT stops the default');
is(args(VERSION_FROM => 'a.pm', ABSTRACT_FROM => 'b.pod')->{ABSTRACT_FROM}, 'b.pod',
    'an ABSTRACT_FROM the file gave is left');
ok(!exists args()->{ABSTRACT_FROM}, 'no VERSION_FROM, no default');

done_testing;
