#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 44;

use vars qw( $CFG_FILE );

use lib 't';

require 'test-common.pl';

use Net::SSH::Perl;
use Net::SSH::Perl::Config;

my $cfg = Net::SSH::Perl::Config->new("foo");

{
    ok( $cfg, 'created config object' );
    $cfg->read_config($CFG_FILE);

    is( $cfg->get('port'), 10000, 'port is 10000' );

    $cfg->set('port', 5000);
    is( $cfg->get('port'), 5000, 'port was set to 5000' );
}

{
    ## Test identity file special case.
    my $if = $cfg->get('identity_files');
    ok( $if, 'got identity_files config' );
    is( scalar @$if, 2, 'got two entries' );
    is( $if->[0], 'identity', 'first entry is "identity"' );
    is( $if->[1], 'identity2', 'second entry is "identity2"' );
}

{
    ## Test "Cipher" config directive, which was broken in versions
    ## prior to 0.64.
    $cfg->merge_directive("Cipher idea");
    is( $cfg->get('cipher'), 'IDEA', 'cipher is IDEA after merge' );
}

my $cfg2 = Net::SSH::Perl::Config->new( "foo", port => 22 );
{
    ## Test whether options given in constructor override config file.
    ok( $cfg2, 'create a new config with an overridden option' );
    $cfg2->read_config($CFG_FILE);
    is( $cfg2->get('port'), 22, 'port is 22' );
}

{
    ## Test whether we can use merge_directive to merge in a directive
    ## in a string.
    $cfg2->merge_directive("RhostsAuthentication no");
    ok( ! $cfg2->get('auth_rhosts'), 'auth_rhosts is false' );
}

my $cfg3 = Net::SSH::Perl::Config->new("dummy");

{
    ## Test grabbing a different Host record from the config file.
    is( $cfg3->{host}, "dummy" ,'host is "dummy"' );
    $cfg3->read_config($CFG_FILE);
    is( $cfg3->get('port'), 5000, 'port is 5000' );
    ok( $cfg3->get('interactive'), 'interactive is true' );
}

{
    ## Test that config file gets read correctly when passed to
    ## Net::SSH::Perl constructor.
    my $ssh = Net::SSH::Perl->new( 'foo', user_config => $CFG_FILE, _test => 1 );
    ok( $ssh, 'make a new SSH object' );
    ok( $ssh->config, 'object has config' );
    is( $ssh->config->get('port'), 10000, 'port for object is 10000' );

    ## Test that Net::SSH::Perl uses the HostName directive to
    ## override the host passed to the constructor.
    is( $ssh->config->get('hostname'), 'foo.bar.com', 'hostname is foo.bar.com' );
    is( $ssh->{host}, 'foo.bar.com', 'host key in object is foo.bar.com' );
}

{
    ## And that constructor overrides work here, as well.
    my $ssh = Net::SSH::Perl->new( 'foo', user_config => $CFG_FILE, port => 22, _test => 1 );
    is( $ssh->config->get('port'), 22, 'port is 22 after override in SSH constructor' );
}

{
    ## And now test whether we can set additional options through
    ## Net::SSH::Perl constructor; and that they override config
    ## file.
    my $ssh = Net::SSH::Perl->new( 'foo', user_config => $CFG_FILE,
                                   options => [ "Port 22",
                                                "RhostsAuthentication no",
                                                "BatchMode no" ],
                                   _test => 1 );

    is( $ssh->config->get('port'), 22, 'port is 22 after override via "options"' );
    ok( ! $ssh->config->get('auth_rhosts'), 'auth_rhosts is false' );
    ok( $ssh->config->get('interactive'), 'interactive is true' );

}

{
    ## Test whether a user we pass in through constructor properly
    ## overrides the absence of a user passed in through login method.
    my $ssh = Net::SSH::Perl->new( 'foo', options => [ "User bar" ], _test => 1 );
    is( $ssh->config->get('user'), 'bar', 'user is "bar"' );
    $ssh->login;
    is( $ssh->config->get('user'), 'bar', 'user is "bar" after ->login' );
}

{
    ## The user we pass to login overrides the one in the config file.
    ## https://github.com/briandfoy/net-ssh-perl/issues/7
    my $ssh = Net::SSH::Perl->new( 'with-user', user_config => $CFG_FILE, _test => 1 );
    is( $ssh->config->get('user'), 'from-file', 'user is from the config file' );
    $ssh->login;
    is( $ssh->config->get('user'), 'from-file', 'login without a user keeps it' );
    $ssh->login('from-login');
    is( $ssh->config->get('user'), 'from-login', 'login with a user overrides it' );
    $ssh->login;
    is( $ssh->config->get('user'), 'from-login', 'login without a user keeps that one' );
    }

{
    ## It also overrides the one we pass to the constructor.
    my $ssh = Net::SSH::Perl->new( 'foo', options => [ "User bar" ], _test => 1 );
    $ssh->login('from-login');
    is( $ssh->config->get('user'), 'from-login', 'login with a user overrides the constructor' );
    }

{
    ## Like OpenSSH, take an equals sign between the name and the value.
    ## https://github.com/briandfoy/net-ssh-perl/issues/70
    for my $option ( 'ConnectTimeout=5', 'ConnectTimeout = 5', 'ConnectTimeout =5', 'ConnectTimeout 5' ) {
        my $ssh = Net::SSH::Perl->new( 'foo', options => [$option], _test => 1 );
        is( $ssh->config->get('connect_timeout'), 5, "set the timeout with '$option'" );
        }

    my $ssh = Net::SSH::Perl->new( 'foo', options => ['User a=b'], _test => 1 );
    is( $ssh->config->get('user'), 'a=b', 'an equals sign in the value stays there' );

    my $cfg = Net::SSH::Perl::Config->new('with-equals');
    $cfg->read_config($CFG_FILE);
    is( $cfg->get('port'), 2022, 'port is from the config file' );
    is( $cfg->get('user'), 'c=d', 'so is the user' );
    is( $cfg->get('interactive'), undef, 'nothing is from the other hosts' );
    }

{
    ## Only a ~ at the start is the home directory. Windows can have one in
    ## the middle of a path, such as C:\Users\RUNNER~1.
    local $ENV{HOME} = '/home/me';
    my %files = (
        '~/.ssh/id'               => '/home/me/.ssh/id',
        'C:/Users/RUNNER~1/id'    => 'C:/Users/RUNNER~1/id',
        '/keys/id~old'            => '/keys/id~old',
        );
    my %options = (
        IdentityFile    => 'identity_files',
        CertificateFile => 'certificate_files',
        );
    for my $option ( sort keys %options ) {
        for my $file ( sort keys %files ) {
            my $cfg = Net::SSH::Perl::Config->new('foo');
            $cfg->merge_directive("$option $file");
            is( $cfg->get( $options{$option} )->[0], $files{$file}, "$option $file" );
            }
        }
    }
