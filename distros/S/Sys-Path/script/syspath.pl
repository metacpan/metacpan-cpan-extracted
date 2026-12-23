#!/usr/bin/env perl

use strict;
use warnings;

use Getopt::Long 'GetOptions';
use Pod::Usage 'pod2usage';
use Sys::Path::SPc;

exit main();

sub main {
    my $help;
    GetOptions('help|h' => \$help) or pod2usage(-exitval => 2);
    pod2usage({
        -exitval  => 0,
        -verbose  => 99,
        -sections => 'NAME|SYNOPSIS|DESCRIPTION',
    }) if $help;

    my @path_types = Sys::Path::SPc->_path_types;
    my %is_path_type = map { ($_ => 1) } @path_types;
    my @arguments = @ARGV ? @ARGV : @path_types;
    my @output;

    for my $argument (@arguments) {
        my ($path_type, $suffix) = $argument =~ m{\A([^/]*)(/.*)?\z}s;
        pod2usage(
            -exitval => 2,
            -message => qq{Unknown path key "$path_type"},
        ) if not $is_path_type{$path_type};

        my $path = Sys::Path::SPc->$path_type;
        if (defined $suffix) {
            $suffix = substr($suffix, 1) if $path =~ m{/\z};
            push @output, "$path$suffix\n";
        }
        else {
            push @output, "$path_type\t$path\n";
        }
    }

    print @output;
    return 0;
}

__END__

=encoding utf-8

=head1 NAME

syspath.pl - print configured system paths

=head1 SYNOPSIS

    syspath.pl
    syspath.pl sysconfdir sharedstatedir
    syspath.pl docdir/meon-web/meon-web/skills/meon-web-website/
    syspath.pl --help

=head1 DESCRIPTION

Print paths configured in L<Sys::Path::SPc>. With no arguments, print every
path in canonical order. With arguments, print them in command-line order.
For each bare key, print the key and its path separated by a tab.

For an argument of the form C<key/suffix>, resolve the key before the first
slash and print only the resulting path. The suffix is appended as supplied,
including any trailing slash. If the configured path already ends in a slash,
it supplies the separator.

C<--help> and C<-h> print this documentation. Accepted path keys are:

    prefix
    localstatedir
    sysconfdir
    datadir
    docdir
    cachedir
    logdir
    spooldir
    rundir
    lockdir
    localedir
    sharedstatedir
    webdir
    srvdir

=head1 ERRORS

An unknown path key terminates the program with a usage error. No path output
is produced if any requested key is unknown.

=cut
