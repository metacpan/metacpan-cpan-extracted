package App::SlimPacker::Trace;
use strict;
use warnings;
our $VERSION = '0.15';

# Loaded with -M by slimpack --run.  When the script ends, writes every
# module it loaded, at compile time or while running, to the file named in
# $ENV{SLIMPACK_TRACE}, one %INC key per line.

my %initial;
sub import { %initial = %INC }

END {
    my $file = $ENV{SLIMPACK_TRACE};
    if (defined $file && open my $fh, '>', $file) {
        for my $inc (sort keys %INC) {
            next if exists $initial{$inc};
            next unless defined $INC{$inc} && !ref $INC{$inc}
                && $INC{$inc} =~ /\Q$inc\E\z/;
            print $fh "$inc\n";
        }
        close $fh;
    }
}

1;

__END__

=head1 NAME

App::SlimPacker::Trace - list the modules a script loads while it runs

=head1 SYNOPSIS

    SLIMPACK_TRACE=modules.txt perl -MApp::SlimPacker::Trace script.pl

=head1 DESCRIPTION

When the script ends, this writes every module it loaded to the file
named in C<SLIMPACK_TRACE>, one C<%INC> key per line, like
C<Moo/Object.pm>. Modules loaded while running count too, not only the
ones loaded at compile time.

L<slimpack> uses it for C<--run>. A script that ends with C<exec> or
C<POSIX::_exit> skips C<END> blocks, so nothing is written.

=head1 SEE ALSO

L<slimpack>, L<App::FatPacker::Trace>

=cut
