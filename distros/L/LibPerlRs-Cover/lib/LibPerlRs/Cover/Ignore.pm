package LibPerlRs::Cover::Ignore;

# The -ignore / +ignore options: which files to leave out, as
# Devel::Cover decides it ("use_file" in Devel/Cover.pm): a file is
# ignored when its name, as the database has it, matches one of the
# regular expressions.
#
# Loaded only by a process that was given such an option.

use strict;
use warnings;

our $VERSION = '0.02';

my @Ignore;

# Compile the patterns. Dies of a pattern that is no regular
# expression, as Devel::Cover does.
sub set {
    @Ignore = map qr/$_/, @_;
}

# The XS side asks about the names it meets: "f\t<name in hex>" lines
# in, "f\t<name in hex>\t<1 to ignore the file, else 0>" lines out.
sub judge {
    my @d;
    for my $hex ($_[0] =~ /^f\t([0-9a-f]*)$/mg) {
        my $file = pack "H*", $hex;
        my $ignored = 0;
        $file =~ $_ and $ignored = 1, last for @Ignore;
        push @d, "f\t$hex\t$ignored";
    }
    join "\n", @d;
}

1;
