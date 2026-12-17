#!/usr/bin/env perl
use v5.16.0;
use strict;
use warnings;
use lib './lib';
use Test::More;
use JSON::Schema::Validate;

my @modules = qw( DateTime/Lite.pm DateTime/Format/ISO8601.pm Time/Piece.pm DateTime.pm );
my %loaded = map{ $_ => defined( $INC{ $_ } ) ? 1 : 0 } @modules;
my $js = JSON::Schema::Validate->new({
    type => 'object',
    properties => {
        email     => { type => 'string', format => 'email' },
        date      => { type => 'string', format => 'date' },
        timestamp => { type => 'string', format => 'date-time' },
        time      => { type => 'string', format => 'time' },
        duration  => { type => 'string', format => 'duration' },
    },
})->register_builtin_formats;

# NOTE: Lazy loading
subtest 'Lazy loading' => sub
{
    foreach my $file ( @modules )
    {
        is( defined( $INC{ $file } ) ? 1 : 0, $loaded{ $file }, "$file not additionally loaded during registration" );
    }
    ok( $js->validate({ email => 'jack@example.org', time => '23:59:59+09:00', duration => 'PT1H' }), 'non-calendar formats work' ) or diag( $js->error );
    ok( !$js->validate({ time => '24:00:00' }), 'invalid clock rejected' );
    ok( !$js->validate({ time => '12:00:00+24:00' }), 'invalid clock offset rejected' );
    foreach my $file ( @modules )
    {
        is( defined( $INC{ $file } ) ? 1 : 0, $loaded{ $file }, "$file not additionally loaded by non-calendar formats" );
    }
};

# NOTE: Calendar formats
subtest 'Calendar formats' => sub
{
    no warnings;
    local $SIG{__WARN__} = sub{};
    ok( $js->validate({ date => '2024-02-29' }), 'leap day accepted' ) or diag( $js->error );
    ok( $js->validate({ timestamp => '2024-02-29T12:34:56.123+09:00' }), 'fractional timestamp with fixed offset accepted' ) or diag( $js->error );
    ok( $js->validate({ timestamp => '2024-02-29T12:34:56Z' }), 'UTC timestamp accepted' ) or diag( $js->error );
    ok( !$js->validate({ date => '2024-13-01' }), 'invalid month rejected' );
    ok( !$js->validate({ date => '2025-02-29' }), 'non-leap day rejected' );
    ok( !$js->validate({ date => '2024-02-30' }), 'impossible day rejected' );
    ok( !$js->validate({ timestamp => '2024-02-30T12:34:56Z' }), 'timestamp with impossible day rejected' );
    ok( !$js->validate({ timestamp => '2024-02-29T12:34:56+24:00' }), 'invalid timestamp offset rejected' );
};

# NOTE: DateTime::Lite preference
subtest 'DateTime::Lite preference' => sub
{
    # Inspect the modules loaded by validation before probing optional availability.
    my %after = map{ $_ => defined( $INC{ $_ } ) ? 1 : 0 } @modules;
    local $@;
    SKIP:
    {
        unless( $after{'DateTime/Lite.pm'} || eval{ require DateTime::Lite; 1 } )
        {
            skip( 'DateTime::Lite is not available', 3 );
        }
        ok( $after{'DateTime/Lite.pm'}, 'validation selected DateTime::Lite' );
        foreach my $file ( qw( DateTime/Format/ISO8601.pm Time/Piece.pm DateTime.pm ) )
        {
            is( $after{ $file }, $loaded{ $file }, "$file not additionally loaded, including after rejected values" );
        }
    };
};

done_testing;

__END__
