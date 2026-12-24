package MooX::Cmd::Tester;
# ABSTRACT: Test helper for MooX::Cmd applications
use strict;
use warnings;
our $VERSION = '1.002';

require Exporter;
use Test::More import => ['!pass'];
use Package::Stash;
use Capture::Tiny qw(:all);
use Scalar::Util  qw(refaddr);

use parent qw(Test::Builder::Module Exporter);

our @EXPORT    = qw(test_cmd test_cmd_ok);
our @EXPORT_OK = qw(test_cmd test_cmd_ok);

our $TEST_IN_PROGRESS;
my $CLASS = __PACKAGE__;

BEGIN
{
    *CORE::GLOBAL::exit = sub {
        return CORE::exit(@_) unless $TEST_IN_PROGRESS;
        MooX::Cmd::Tester::Exited->throw($_[0]);
    };
}


sub result_class { 'MooX::Cmd::Tester::Result' }


sub test_cmd
{
    my ($app, $argv) = @_;

    my $result    = _run_with_capture($app, $argv);
    my $exit_code = defined $result->{error} ? ((0 + $!) || -1) : 0;

    $result->{error}
      and eval { $result->{error}->isa('MooX::Cmd::Tester::Exited') }
      and $exit_code = ${$result->{error}};

    result_class->new(
        {
            exit_code => $exit_code,
            %$result,
        }
    );
}


sub test_cmd_ok
{
    my $rv = test_cmd(@_);

    my $test_ident = $rv->app . " => [ " . join(" ", @{$_[1]}) . " ]";
    ok(!$rv->error, "Everythink ok running cmd $test_ident") or diag($rv->error);
    # no error and cmd means, we're reasonable successful so far
    $rv
      and not $rv->error
      and $rv->cmd
      and $rv->cmd->command_name
      and ok($rv->cmd->command_commands->{$rv->cmd->command_name}, "found command at $test_ident");

    $rv;
}

## no critic qw(ProhibitSubroutinePrototypes)
sub _capture_merged(&)
{
    my $code = shift;
    my ($stdout, $stderr, $merged, $ok);
    if ($^O eq 'MSWin32')
    {
        ($stdout, $stderr, $ok) = tee { $code->(); };
        $merged = $stdout . $stderr;
    }
    else
    {
        ($merged) = tee_merged
        {
            ($stdout, $stderr, $ok) = tee { $code->() };
        };
    }
    ($stdout, $stderr, $merged, $ok);
}

sub _run_with_capture
{
    my ($app, $argv) = @_;

    my ($execute_rv, $cmd, $cmd_name, $error);

    my ($stdout, $stderr, $merged, $ok) = _capture_merged
    {
        eval {
            local $TEST_IN_PROGRESS = 1;
            local @ARGV             = @$argv;

            my $tb = $CLASS->builder();

            $cmd = ref $app ? $app : $app->new_with_cmd;
            ref $app and $app = ref $app;
            my $test_ident = "$app => [ " . join(" ", @$argv) . " ]";
            ok($cmd->isa($app), "got a '$app' from new_with_cmd");
            @$argv
              and defined($cmd_name = $cmd->command_name)
              and ok((grep { index($cmd_name, $_) != -1 } @$argv), "proper cmd name from $test_ident");
            ok(scalar @{$cmd->command_chain} <= 1 + scalar @$argv, "\$#argv vs. command chain length testing $test_ident");
            @$argv and ok($cmd->command_chain_end == $cmd->command_chain->[-1], "command_chain_end ok");

            unless ($execute_rv = $cmd->execute_return)
            {
                my ($command_execute_from_new, $command_execute_method_name);
                my $cce = $cmd->can("command_chain_end");
                $cce                      and $cce                      = $cce->($cmd);
                $cce                      and $command_execute_from_new = $cce->can("command_execute_from_new");
                $command_execute_from_new and $command_execute_from_new = $command_execute_from_new->($cce);
                $command_execute_from_new or $command_execute_method_name = $cce->can('command_execute_method_name');
                $command_execute_method_name
                  and $execute_rv =
                  [$cce->can($command_execute_method_name->($cce))
                      ->($cce, refaddr($cce) == refaddr($cmd) ? () : (\@ARGV, $cmd->command_chain))
                  ];
            }
            1;
        } or $error = 1;
        $@ and $error = $@;
    };

    return {
        app        => $app,
        cmd        => $cmd,
        stdout     => $stdout,
        stderr     => $stderr,
        output     => $merged,
        error      => $error,
        execute_rv => $execute_rv,
    };
}

{
    ## no critic qw(ProhibitMultiplePackages)
    package    # no-index
      MooX::Cmd::Tester::Result;

    sub new
    {
        my ($class, $arg) = @_;
        bless $arg => $class;
    }
}

my $res = Package::Stash->new("MooX::Cmd::Tester::Result");
for my $attr (qw(app cmd stdout stderr output error execute_rv exit_code))
{
    $res->add_symbol('&' . $attr, sub { $_[0]->{$attr} });
}

{
    ## no critic qw(ProhibitMultiplePackages)
    package    # no-index
      MooX::Cmd::Tester::Exited;

    sub throw
    {
        my ($class, $code) = @_;
        defined $code or $code = 0;
        my $self = (bless \$code => $class);
        ## no critic qw(RequireCarping)
        die $self;
    }
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MooX::Cmd::Tester - Test helper for MooX::Cmd applications

=head1 VERSION

version 1.002

=head1 SYNOPSIS

  use Test::More;
  use MooX::Cmd::Tester;    # before the application, to catch its exit
  use MyApp;

  my $rv = test_cmd_ok( MyApp => [qw( greet World )] );

  is( $rv->stdout, "Hello, World!\n", 'greets' );
  is( $rv->stderr, '', 'no warnings' );
  is_deeply( $rv->execute_rv, [1], 'return value of execute' );
  is( $rv->exit_code, 0, 'success' );

  done_testing;

C<MyApp> is the application of the L<MooX::Cmd/SYNOPSIS>.

=head1 DESCRIPTION

The test coverage of most CLI apps is somewhere between poor and wretched.
MooX::Cmd::Tester takes the same approach as L<App::Cmd::Tester> to ease
writing tests for them: the application runs inside the test process, and
C<exit> in code compiled after this module is loaded ends the command
instead of the test.

=head2 result_class

Builder for result class to use. Returns C<MooX::Cmd::Tester::Result> by
default.

=head2 test_cmd

  my $rv = test_cmd( MyApp => \@argv );

test_cmd invokes the app with the given argv as if it was called from the
command line and captures the output, the return values and the exit code.

It runs some tests of its own, which check that the class, the command name
and the command chain fit the arguments.

It returns an object with following attributes/accessors:

=over

=item app - Name of package of App

=item cmd - The application object; its L<MooX::Cmd::Role/command_chain> holds the commands

=item stdout - Content of stdout

=item stderr - Content of stderr

=item output - Content of merged stdout and stderr

=item error - the exception thrown by running the application (if any)

=item execute_rv - return values from execute

=item exit_code - the code passed to C<exit>, 0 on success, on an error C<$!> if
set and -1 otherwise

=back

=head2 test_cmd_ok

  my $rv = test_cmd_ok( MyApp => \@argv );

Runs C<test_cmd> and additionally tests that there was no error (a call of
C<exit> counts as one) and that the command name is a known command.

Returns the same object C<test_cmd> returns.

If an error occurred, no additional test is done (behavior as C<test_cmd>).

=head1 ACKNOWLEDGEMENTS

MooX::Cmd::Tester is I<inspired> by L<App::Cmd::Tester> from Ricardo Signes.
In fact, I reused the entire design and adopt it to the requirements of
MooX::Cmd.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-moox-cmd/issues>.

=head2 IRC

Join C<#web-simple> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
