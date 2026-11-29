#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# the plan goes first, inside BEGIN: use_ok reports at compile time, and a
# plan printed after it would land in the middle of the TAP stream
BEGIN {
    plan tests => 5;
    use_ok( 'Template::Stencil' ) || print "Bail out!\n";
}

diag( "Testing Template::Stencil $Template::Stencil::VERSION, Perl $], $^X" );

# One version everywhere it is written down: the module, PSGI, the C macros
# in stencil.h and the newest Changes entry.
{
    my $v = $Template::Stencil::VERSION;
    require Template::Stencil::PSGI;
    is($Template::Stencil::PSGI::VERSION, $v, "Template::Stencil::PSGI is $v too");
    SKIP: {
        skip 'not in the distribution directory', 3 unless -e 'include/stencil.h' && -e 'Changes';
        my $header = do { local $/; open my $fh, '<', 'include/stencil.h' or die $!; <$fh> };
        my ($str)        = $header =~ /#define STENCIL_VERSION_STRING "([^"]+)"/;
        my ($maj, $min)  = ($header =~ /#define STENCIL_VERSION_MAJOR (\d+)/,
                            $header =~ /#define STENCIL_VERSION_MINOR (\d+)/);
        is($str, $v, "STENCIL_VERSION_STRING is $v");
        is(sprintf('%d.%02d', $maj, $min), $v, 'STENCIL_VERSION_MAJOR/MINOR agree');
        my $changes = do { local $/; open my $fh, '<', 'Changes' or die $!; <$fh> };
        my ($top) = $changes =~ /^(\d+\.\d+)\s/m;
        is($top, $v, "the newest Changes entry is $v");
    }
}

my $caps = Template::Stencil::_stencil_built();
my @have;
push @have, 'computed-goto'  if $caps & 0x01;
push @have, 'builtin-expect' if $caps & 0x02;
push @have, 'sse2'           if $caps & 0x04;
push @have, 'sse4.2'         if $caps & 0x08;
push @have, 'avx2'           if $caps & 0x10;
push @have, 'neon'           if $caps & 0x20;
diag( sprintf 'stencil built: 0x%02x (%s)', $caps,
    @have ? join(', ', @have) : 'portable fallbacks only' );
