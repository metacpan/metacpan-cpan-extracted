package Local::IncSuspectDump;

use strict;
use warnings;

# Loaded into a child perl through PERL5OPT (-MLocal::IncSuspectDump)
# by t/1037-auth-load-path.t. At process exit it appends the loaded
# modules that match the libcrypto clash surface (the SSL stack and
# the web stack) to the file named by DD_INC_DUMP, one per line,
# prefixed with the process's own $0. A process that loaded none of
# them appends nothing. The point is evidence: which processes in a
# command's chain carried a module they did not need.

my @SUSPECTS = (
    'IO/Socket/SSL.pm',
    'Net/SSLeay.pm',
    'Dancer2.pm',
    'Developer/Dashboard/Web/App.pm',
    'Developer/Dashboard/Web/Server.pm',
);

END {
    my $dump = $ENV{DD_INC_DUMP};
    return if !defined $dump || $dump eq '';
    my @found = grep { $INC{$_} } @SUSPECTS;
    return if !@found;
    if ( open my $fh, '>>', $dump ) {
        print {$fh} "$_\t$0\n" for @found;
        close $fh;
    }
}

1;

__END__

=pod

=head1 NAME

Local::IncSuspectDump - a %INC witness for the libcrypto clash surface

=head1 PURPOSE

Loaded into a child perl through PERL5OPT, this module records
at process exit which of the clash-surface modules (the SSL
stack and the product web stack) the process loaded, appending
one line per suspect to the file named by the DD_INC_DUMP
environment variable.

=head1 WHY IT EXISTS

Item 71: the d2 auth command carried the web stack and its
libcrypto into a process that serves nothing, and the failure
that produced - an abort on a dual-libcrypto machine - left no
Perl-level trace to assert on. A test that wants to pin the load
path needs a witness inside the child processes; this module is
that witness, small enough that its own loads cannot disturb
the chain it observes.

=head1 WHEN TO USE

Use when a test needs evidence of what a command's process
chain actually loaded - currently the auth load-path pin. Do
not use it in product code; it is test infrastructure.

=head1 HOW TO USE

    PERL5LIB=<tree>/t/lib PERL5OPT=-MLocal::IncSuspectDump \
        DD_INC_DUMP=/path/to/dump.txt perl bin/d2 auth add-user ...

Each process in the chain that loaded a suspect appends lines
of the form C<module-path TAB $0>; a chain that loaded none
leaves the file absent or empty.

=head1 WHAT USES IT

t/1037-auth-load-path.t loads it into the d2 auth command chain
and asserts the dump names no suspect module.

=head1 EXAMPLES

A dump line from the auth chain before the load-path fix:

    Net/SSLeay.pm	developer-dashboard auth add-user ...

=cut
