package GRUB::Config;

use v5.38;
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

our $VERSION = '0.01';

sub parse {
    shift;
    return GRUB::Config::Parser->parse(@_);
}

sub compile {
    shift;
    return GRUB::Config::Compiler->compile(@_);
}

sub run {
    my ($class, $program, $options) = @_;
    return GRUB::Config::Runtime->new($options->%*)->run($program);
}

1;

=head1 NAME

GRUB::Config - parse, compile, and run GRUB configuration scripts

=head1 VERSION

version 0.0.3

=head1 SYNOPSIS

    use GRUB::Config;

    my $ast = GRUB::Config->parse($text);
    my $program = GRUB::Config->compile($ast);
    my $result = GRUB::Config->run($program, {
        dispatch_command => sub { return { type => 'unhandled' } },
    });

=head1 DESCRIPTION

C<parse> and C<compile> forward their arguments to
L<GRUB::Config::Parser> and L<GRUB::Config::Compiler>, respectively.
C<run> creates a new L<GRUB::Config::Runtime> using the named constructor
arguments in the options hash reference, then runs the compiled program.
Each call to C<run> creates a separate runtime.

=cut
