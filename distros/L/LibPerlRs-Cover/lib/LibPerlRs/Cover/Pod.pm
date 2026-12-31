package LibPerlRs::Cover::Pod;

# Pod coverage, as Devel::Cover 1.52 asks Pod::Coverage for it
# (Devel::Cover.pm, "get_cover"): a sub is listed under the pod
# criterion when Pod::Coverage has it among the covered or the
# uncovered symbols of its package.
#
# The code taken from Devel::Cover is
#   Copyright 2001-2026, Paul Johnson (paul@pjcj.net)
# and, like the rest of this file, is licensed under the same terms
# as Perl itself. See the LICENSE file of this distribution.
#
# Loaded only by a process that meets a sub the database does not
# describe yet.

use strict;
use warnings;

use B ();

our $VERSION = '0.03';

my %Pod;  # package => Pod::Coverage object, or 0

# Which class to ask: Pod::Coverage::CountParents when it is there,
# as Devel::Cover prefers it. "" when there is none.
sub class {
    my ($nocp) = @_;
    local ($@, $SIG{__DIE__});
    return "Pod::Coverage::CountParents"
        if !$nocp && eval { require Pod::Coverage::CountParents; 1 };
    eval { require Pod::Coverage; Pod::Coverage->VERSION(0.06); 1 }
        ? "Pod::Coverage" : "";
}

# @options: what followed "pod-" in "-coverage pod-also_private-xx",
# split on "-".
sub options {
    my %opts;
    my $p;
    for (@_) {
        if (/^package|(?:also_)?private|trustme|pod_from|nocp$/) {
            $opts{ $p = $_ } = [];
        } elsif ($p) {
            push @{ $opts{$p} }, $_;
        }
    }
    for my $p (qw( private also_private trustme )) {
        next unless exists $opts{$p};
        $_ = qr/$_/ for @{ $opts{$p} };
    }
    %opts
}

# $want: the lines "kind <TAB> root address <TAB> CV address <TAB>
# flags" the XS side asked with; those with "p" among the flags are
# for us. Returns, per such line, "r <TAB> root" and, when
# Pod::Coverage has an opinion on the sub,
#   p <TAB> root <TAB> 1 (documented) or 0
sub describe {
    my ($want, @options) = @_;
    local ($@, $!, $_);
    local @SIG{qw(__DIE__ __WARN__)};
    my %opts  = options(@options);
    my $class = class(delete $opts{nocp});
    my @out;
    for my $line (split /\n/, $want) {
        my ($kind, $root, $addr, $flags) = split /\t/, $line;
        next unless defined $flags && $flags =~ /p/;
        push @out, "r\t$root";
        next unless $class;
        eval {
            # A B object is a blessed reference to the address.
            my $cv = bless \(my $a = $addr + 0), "B::CV";
            my $gv = $cv->GV;
            return if !$gv || $gv->isa("B::SPECIAL") || !$gv->can("SAFENAME");
            my $name = $gv->SAFENAME;
            my $pkg  = $gv->STASH->NAME;
            my $pod  = $Pod{$pkg} ||= $class->new(package => $pkg, %opts) || 0
                or return;
            my $covered;
            for ($pod->covered) {
                $covered = 1, last if $_ eq $name;
            }
            unless ($covered) {
                for ($pod->uncovered) {
                    $covered = 0, last if $_ eq $name;
                }
            }
            push @out, "p\t$root\t$covered" if defined $covered;
            1
        };
    }
    join "\n", @out
}

1;
