use strict;
use warnings;

# A walk leaks no memory: the process stops growing once each kind of walk has
# run a while. The size comes from ps, so this is skipped without one

use Test::More;

use FindBin ();

use Data::Dig::XS;

use lib "$FindBin::Bin/../t/lib";
use Local::Item;

# Each case walks often enough that one value leaked in each walk, at 24 bytes
# or more, would show as over 2,000 KB
my $walk_count     = 100_000;
my $most_growth_kb = 1_000;

if ( !memory_in_kb() ) {
    plan skip_all => 'ps does not give the size of this process';
} else {
    plan tests => 1;
}

subtest "$walk_count walks don't make the process grow" => sub {
    my $item  = Local::Item->new( numbers => [ 1 .. 5 ], data => { list => [ { key => 'value' } ] } );
    my @steps = qw(itself data list 0 key);

    # The handover, without Data::Dig
    no warnings 'once';
    *Data::Dig::_dig_generic = sub {    ## no critic (ProtectPrivateVars) the handover
        my @args = @_;

        die "handed over\n" if $args[-1] eq 'missing';

        return qw(handed over);
    };

    my @cases = (
        { why => 'keys and indexes', walk => sub { my $value = Data::Dig::XS::dig( $item->{data}, 'list', 0, 'key' ) } },
        { why => 'methods',              walk => sub { my $value  = Data::Dig::XS::dig( $item, @steps ) } },
        { why => 'a list from a method', walk => sub { my @values = Data::Dig::XS::dig_m( $item, qw(itself numbers) ) } },
        { why => 'a walk that stops',    walk => sub { my $value  = Data::Dig::XS::dig( $item, qw(itself name itself) ) } },
        { why => 'void context',         walk => sub { Data::Dig::XS::dig( $item, qw(itself numbers) ) } },
        { why => 'a new object',         walk => sub { my $value = Data::Dig::XS::dig( $item, qw(new_item itself name) ) } },
        {   why  => 'a method that dies',
            walk => sub {
                my $lived = eval { Data::Dig::XS::dig( $item, qw(itself fail), @steps ) };
            }
        },
        { why => 'a handover', walk => sub { my @values = Data::Dig::XS::dig( $item, qw(itself not_there) ) } },
        {   why  => 'a handover that dies',
            walk => sub {
                my $lived = eval { Data::Dig::XS::dig( $item, qw(itself missing) ) };
            }
        },
        {   why  => q{the caller's $@ is saved},
            walk => sub { local $@ = 'an error'; my $value = Data::Dig::XS::dig( $item, @steps ) }
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $walk = $case->{walk};

        # The first walks may grow the process up to the most it needs
        for ( 1 .. 1_000 ) { $walk->() }

        my $before_kb = memory_in_kb();
        for ( 1 .. $walk_count ) { $walk->() }
        my $growth_kb = memory_in_kb() - $before_kb;

        ok( $growth_kb < $most_growth_kb, $case->{why} )
            or diag "The process grew by $growth_kb KB";
    }
};

# 0 if ps can't say
sub memory_in_kb {
    my $output = qx{ps -o rss= -p $$ 2>&1};    ## no critic (ProhibitBacktickOperators) core only

    my $memory_in_kb = defined $output && $output =~ /\A \s* (\d+) \s* \z/x ? $1 : 0;

    return $memory_in_kb;
}
