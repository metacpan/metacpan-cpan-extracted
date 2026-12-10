#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use File::Temp;

use XS::Logger;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test::XSLogger qw{:all};

{ package Path;
    sub TIESCALAR { my ( $class, $path ) = @_; return bless [ $path, undef ], $class }
    sub FETCH     { my $self = shift; $self->[1]->() if $self->[1]; return $self->[0] }
    sub STORE     { }
}

my $tmp     = File::Temp->newdir( 'DIR' => '/tmp', 'TEMPLATE' => 'xslogger-test.XXXXX' );
my $logfile = $tmp->dirname . '/tied.log';

our $l;
my $tie = tie $XS::Logger::PATH_FILE, 'Path', $logfile;

# a tied PATH_FILE that just returns a path still works
$l = XS::Logger->new( { quiet => 1, color => 0 } );
$l->info("method mode");
logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'method mode', test => 'tied PATH_FILE: a logger without a path logs there' );
is $l->get_file_path, $logfile, 'tied PATH_FILE: get_file_path returns the fetched path';
{
    local $SIG{__WARN__} = sub { };    # function mode echoes on stderr
    open( my $save, '>&', \*STDERR ) or die;
    open( STDERR, '>', '/dev/null' ) or die;
    XS::Logger::info("function mode");
    open( STDERR, '>&', $save ) or die;
}
logfile_last_line_like( $logfile, level => 'INFO', color => 0, msg => 'function mode', test => 'tied PATH_FILE: function mode logs there' );

# a FETCH that destroys the logger: the logger is not used afterwards
$tie->[1] = sub { XS::Logger::DESTROY($main::l) };
$l = XS::Logger->new( { quiet => 1, color => 0 } );
ok !eval { $l->info("destroyed in FETCH"); 1 }, 'FETCH destroying the logger: the log call croaks';
like $@, qr{^not an XS::Logger object}, 'FETCH destroying the logger: not an XS::Logger object';

$l = XS::Logger->new( { quiet => 1, color => 0 } );
ok !eval { $l->get_file_path; 1 }, 'FETCH destroying the logger: get_file_path croaks';
like $@, qr{^not an XS::Logger object}, 'FETCH destroying the logger: get_file_path refuses it';

undef $tie;
untie $XS::Logger::PATH_FILE;

done_testing;
