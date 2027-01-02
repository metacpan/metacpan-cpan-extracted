#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Test::More;

use Net::SSH::Perl;

=encoding utf8

=head1 NAME

22-encoded-commands.t - check the warning for commands that aren't UTF-8

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/18>

Commands have to be bytes, encoded as UTF-8. People often pass text that
they got from an XML parser, which has decoded it to Unicode characters.
The server then gets the wrong bytes, or it closes the connection because
the encryption used perl's internal version of the string.

The module can't be sure that a string isn't encoded, but there are two
good signs. Perl has marked the string as Unicode, or its bytes aren't
valid UTF-8. The module warns about either one. The input for a command can
be any binary data, so only the first sign counts there.

This test stops each command before it uses the connection, so it doesn't
need a server.

=cut

# The same string, marked as Unicode as if it came from a parser
sub marked { my $string = shift; utf8::upgrade($string); $string }

my $pound = "echo \xC2\xA35";    # echo £5, in UTF-8

my @commands = (
    # name                              command               warns
    [ 'ASCII',                          'echo hello',         0 ],
    [ 'UTF-8',                          $pound,               0 ],
    [ 'decoded, but looks like ASCII',  marked('echo hello'), 1 ],
    [ 'decoded, with a pound sign',     marked("echo \xA35"), 1 ],
    [ 'decoded, with a euro sign',      "echo 5\x{20AC}",     1 ],
    [ 'Latin-1',                        "echo \xA35",         1 ],
    );

my @inputs = (
    [ 'ASCII',                          'hello',              0 ],
    [ 'binary data',                    "\x00\xFF\xA3",       0 ],
    [ 'decoded, but looks like ASCII',  marked('hello'),      1 ],
    );

for my $protocol ( 1, 2 ) {
    subtest "SSH$protocol" => sub {
        my $ssh = eval {
            my $ssh = Net::SSH::Perl->new( 'dummy',
                _test       => 1,
                protocol    => $protocol,
                user_config => File::Spec->devnull );
            $ssh->set_protocol($protocol);
            $ssh;
            } or plan skip_all => "Can't use protocol $protocol: $@";

        no strict 'refs';
        no warnings 'redefine';
        my $first = $protocol == 1 ? '_setup_connection' : '_session_channel';
        local *{"Net::SSH::Perl::SSH${protocol}::$first"} = sub { die "stopped\n" };

        for my $method (qw( cmd open2 )) {
            warns( $ssh, $method, "command, $_->[0]", $_->[2], $_->[1] ) for @commands;
            }
        warns( $ssh, 'cmd', "input, $_->[0]", $_->[2], 'cat', $_->[1] ) for @inputs;
        };
    }

done_testing;

sub warns {
    my($ssh, $method, $name, $expected, @args) = @_;
    my @before = map { utf8::is_utf8($_) ? 1 : 0 } @args;
    my @warnings;
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { $ssh->$method(@args) };
        }
    is $@, "stopped\n", "$method gets as far as the connection: $name";
    if( $expected ) {
        is scalar @warnings, 1, "$method warns: $name";
        like $warnings[0], qr/^argument does not look like encoded byte data at \Q${\ __FILE__ }\E/,
            'the warning has the reason and the file';
        }
    else {
        is "@warnings", '', "$method doesn't warn: $name";
        }
    is_deeply [ map { utf8::is_utf8($_) ? 1 : 0 } @args ], \@before, "the strings don't change";
    }
