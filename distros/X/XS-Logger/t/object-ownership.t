#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use Config;
use File::Temp;

use XS::Logger;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

my $tmp = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );

# each case runs in a child perl: a crash fails one test, not the suite
my $prelude = q{use strict; use warnings; use XS::Logger; my $f = shift;};

my @cases = (
    [ 'forged scalar object, method call',
        q{my $o = bless \(my $x = 0x41414141), 'XS::Logger'; eval { $o->get_level; 1 } and die "no croak"; print $@},
        qr{^not an XS::Logger object} ],
    [ 'forged scalar object, log call',
        q{my $o = bless \(my $x = 0x41414141), 'XS::Logger'; eval { $o->info("x"); 1 } and die "no croak"; print $@},
        qr{^not an XS::Logger object} ],
    [ 'forged scalar object, setter',
        q{my $o = bless \(my $x = 0x41414141), 'XS::Logger'; eval { $o->set_level(1); 1 } and die "no croak"; print $@},
        qr{^not an XS::Logger object} ],
    [ 'forged scalar object, DESTROY only',
        q{{ my $o = bless \(my $x = 0x6000000000a0), 'XS::Logger'; } print "survived\n"},
        qr{^survived$}m ],
    [ 'hash in a subclass',
        q{@My::Log::ISA = ('XS::Logger'); my $o = bless { level => 0 }, 'My::Log'; eval { $o->info("hello"); 1 } and die "no croak"; print $@},
        qr{^not an XS::Logger object} ],
    [ 'explicit DESTROY then scope exit',
        q{my $l = XS::Logger->new({ path => $f, quiet => 1 }); $l->info("x"); $l->DESTROY; eval { $l->info("y"); 1 } and die "no croak"; print $@; undef $l; print "survived\n"},
        qr{^not an XS::Logger object.*\nsurvived$}s ],
    [ 'Storable freeze',
        q{use Storable qw(freeze); my $l = XS::Logger->new({ path => $f, quiet => 1 }); eval { freeze([$l]); 1 } and die "no croak"; print $@},
        qr{^XS::Logger objects cannot be serialised or cloned} ],
    [ 'Storable dclone',
        q{use Storable qw(dclone); my $cfg = { log => XS::Logger->new({ path => $f, quiet => 1 }) }; eval { dclone($cfg); 1 } and die "no croak"; print $@; undef $cfg; print "survived\n"},
        qr{^XS::Logger objects cannot be serialised or cloned.*\nsurvived$}s ],
    [ 'copy of the referent is not a logger',
        q{my $l = XS::Logger->new({ path => $f, quiet => 1 }); my $c = $$l; my $o = bless \$c, 'XS::Logger'; eval { $o->info("x"); 1 } and die "no croak"; print $@},
        qr{^not an XS::Logger object} ],
);

foreach my $case (@cases) {
    my ( $name, $code, $expect ) = @$case;
    my ( $status, $out ) = run_perl( "$prelude $code", $tmp->dirname . '/ownership.log' );
    is $status, 0, "$name: child exits cleanly" or diag $out;
    like $out, $expect, "$name: expected outcome";
}

SKIP: {
    skip 'perl without ithreads', 2 unless $Config{useithreads};
    my ( $status, $out ) = run_perl( $prelude . q{
        use threads;
        my $l = XS::Logger->new({ path => $f, quiet => 1 });
        $l->info("parent");
        my $seen = threads->create(sub { eval { $l->get_level; 1 } ? "a logger" : "no logger" })->join;
        $l->info("parent again");
        undef $l;
        print "thread saw $seen\n";
    }, $tmp->dirname . '/threads.log' );
    is $status, 0, 'threads: child exits cleanly' or diag $out;
    like $out, qr{^thread saw no logger$}m, 'threads: the logger is not cloned into a thread';
}

{
    my $logfile = $tmp->dirname . '/live.log';
    my $log     = XS::Logger->new( { path => $logfile, quiet => 1, color => 0 } );
    $log->info("still works");
    logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'still works', test => 'a real logger still logs' );
}

done_testing;
