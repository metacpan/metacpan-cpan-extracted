#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Target
  qw(patterns_match validate_patterns instance_matches compile_patterns compile_targets);

ok( patterns_match( [],    'anything' ), 'empty matches all' );
ok( patterns_match( undef, 'anything' ), 'undef matches all' );

ok( patterns_match( ['web-01'],  'web-01' ),  'whole name' );
ok( !patterns_match( ['web-01'], 'web-012' ), 'whole name is anchored' );
ok( !patterns_match( ['web'],    'web-01' ),  'whole name is not a prefix' );

ok( patterns_match( ['web*'],  'web-01' ), 'glob prefix' );
ok( patterns_match( ['*-01'],  'web-01' ), 'glob suffix' );
ok( !patterns_match( ['web*'], 'db-01' ),  'glob no match' );
ok( patterns_match( ['*'],     'db-01' ),  'glob everything' );
ok( !patterns_match( ['w.b*'], 'wxb-01' ), 'glob quotes dots' );

ok( patterns_match( ['/^db-\d+$/'],  'db-42' ),  'regex' );
ok( !patterns_match( ['/^db-\d+$/'], 'db-x' ),   'regex no match' );
ok( patterns_match( ['/db/'],        'mydb01' ), 'regex is not anchored' );

ok( patterns_match( [ 'nope', 'web*' ], 'web-01' ), 'any pattern matches' );
ok( patterns_match( ['web*'], [ 'db', 'web-02' ] ), 'any name matches' );
ok( patterns_match( compile_patterns( ['web*'] ), 'web-1' ),
    'compiled patterns' );

ok( eval { validate_patterns( [ 'a', 'b*', '/c/' ] ); 1 }, 'valid patterns' );
ok( !eval { validate_patterns( ['/(/'] );             1 }, 'bad regex' );
ok( !eval { validate_patterns( ['//'] );              1 }, 'empty regex' );
ok( !eval { validate_patterns( ['a--b'] );            1 }, 'bad whole name' );
ok( !eval { validate_patterns( [''] );                1 }, 'empty pattern' );
ok( !eval { validate_patterns('a');                   1 }, 'not a array' );

my $instance = {
    slug     => 'www',
    group    => 'web',
    groups   => [ 'dmz', 'linux' ],
    instance => 'web-01',
};
ok( instance_matches( { slugs   => ['www'] }, $instance ), 'slug only' );
ok( instance_matches( { groups  => ['dmz'] }, $instance ), 'secondary group' );
ok( !instance_matches( { groups => ['dmz'], primary_only => 1 }, $instance ),
    'primary only' );
ok( instance_matches( { groups => ['web'], primary_only => 1 }, $instance ),
    'primary only, primary group' );
ok(
    !instance_matches( { slugs => ['www'], instances => ['db*'] }, $instance ),
    'all must match'
);
ok(
    instance_matches(
        { slugs => ['www'], groups => ['linux'], instances => ['web*'] },
        $instance
    ),
    'all match'
);

# OS, OS release, and kernel
ok( !eval { validate_patterns( ['Debian GNU/Linux 13 (trixie)'] ); 1 },
    'text is not a valid name' );
ok( eval { validate_patterns( ['Debian GNU/Linux 13 (trixie)'], 1 ); 1 },
    'text pattern' );
ok( !eval { validate_patterns( ['/(/'], 1 ); 1 }, 'bad regex as text' );
ok(
    patterns_match( ['FreeBSD 14.3-RELEASE-p4'], 'FreeBSD 14.3-RELEASE-p4', 1 ),
    'raw text pattern'
);
ok( !patterns_match( ['FreeBSD 14.3-RELEASE'], 'FreeBSD 14.3-RELEASE-p4', 1 ),
    'text is whole' );

my $freebsd = {
    %{$instance},
    os         => 'freebsd',
    os_release => 'FreeBSD 14.3-RELEASE-p4',
    kernel     => '14.3-RELEASE-p2',
};
my $compiled = compile_targets(
    {
        group_targets      => ['web'],
        os_targets         => ['freebsd'],
        os_release_targets => ['FreeBSD 14.*'],
        kernel_targets     => ['/^14\.3-/'],
    }
);
ok( instance_matches( $compiled, $freebsd ), 'OS, release, and kernel match' );
ok(
    !instance_matches( $compiled, $instance ),
    'no inventory never matches OS targets'
);
ok(
    !instance_matches(
        compile_targets( { os_targets => ['linux'] } ), $freebsd
    ),
    'other OS'
);
ok(
    instance_matches(
        compile_targets(
            { os_release_targets => ['FreeBSD 14.3-RELEASE-p4'] }
        ),
        $freebsd
    ),
    'whole release'
);

# virtualization, the type or what it runs under
my $vm = { %{$instance}, virtualization_type => 'vm', virtualization => 'kvm' };
ok( instance_matches( { virtualizations => ['vm'] }, $vm ),
    'virtualization type' );
ok( instance_matches( { virtualizations => ['kvm'] }, $vm ),
    'virtualization name' );
ok( !instance_matches( { virtualizations => ['jail'] }, $vm ),
    'other virtualization' );
ok( !instance_matches( { virtualizations => ['none'] }, $instance ),
    'no inventory never matches virtualization' );
ok(
    !instance_matches(
        compile_targets( { kernel_targets => ['14.3-RELEASE-p4'] } ), $freebsd
    ),
    'kernel differs from userland'
);
ok(
    !instance_matches(
        compile_targets( { slug_targets => ['www'], os_targets => ['linux'] } ),
        $freebsd
    ),
    'every kind must match'
);
ok(
    instance_matches(
        compile_targets(
            { group_targets => ['dmz'], group_targets_primary_only => 1 }
        ),
        $instance
    ) == 0,
    'compile_targets passes primary only'
);
ok(
    !instance_matches(
        compile_targets( { slug_targets => ['www'], needs_reboot => 1 } ),
        $instance
    ),
    'needs reboot, not known to'
);
ok(
    instance_matches(
        compile_targets( { slug_targets => ['www'], needs_reboot => 1 } ),
        { %{$instance}, reboot_required => 1 }
    ),
    'needs reboot'
);
ok(
    instance_matches(
        compile_targets( { slug_targets => ['www'], needs_reboot => 0 } ),
        $instance
    ),
    'needs reboot off'
);
my $error = '';

if (
    !eval {
        compile_targets(
            { slug_targets => ['a--b'], os_targets => 'freebsd' } );
        1;
    }
  )
{
    $error = $EVAL_ERROR;
}
like( $error, qr/"os_targets" must be a array/, 'compile_targets non-array' );
like( $error, qr/not a valid name/, 'compile_targets lists every problem' );

done_testing;
