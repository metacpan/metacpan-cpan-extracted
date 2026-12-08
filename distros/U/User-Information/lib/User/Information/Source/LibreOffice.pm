# Copyright (c) 2026 Philipp Schafft

# licensed under Artistic License 2.0 (see LICENSE file)

# ABSTRACT: generic module for extracting information from user accounts


package User::Information::Source::LibreOffice;

use v5.20;
use strict;
use warnings;

use Carp;

use User::Information::Path;
use XML::XPath;

our $VERSION = v0.06;

use constant _LOAD_PATH_GLOBAL => User::Information::Path->new([qw(libreoffice userprofile)]);

my %_map = map {$_ => User::Information::Path->new(_LOAD_PATH_GLOBAL, [$_])} qw(
    o sn postalcode givenname initials telephonenumber street st l c homephone title position facsimiletelephonenumber mail
);

# ---- Private helpers ----

sub _load {
    my ($base, $info, $key) = @_;
    my $fh = $base->file(['aggregate', 'storage', 'config', 'ro', 'directory'], extra => 'libreoffice/4/user/registrymodifications.xcu', open => 'r');
    my $xp = XML::XPath->new(ioref => $fh);
    my $nodeset = $xp->find('/oor:items/item[@oor:path="/org.openoffice.UserProfile/Data"]/prop');

    foreach my $node ($nodeset->get_nodelist) {
        my $key = $node->getAttribute('oor:name');
        my $value = $node->find('value')->string_value;

        next if !defined($key) || !length($key) || !defined($value) || !length($value);
        next unless defined $_map{$key};
        $base->_value_add($_map{$key}, {raw => $value});
    }

    die; # we are fine as we added all values above. So just terminating this to avoid overwrites.
}

sub _load_fullname {
    my ($base, $info, $key) = @_;
    my $givenname = $base->get($_map{givenname}, default => undef);
    my $sn = $base->get($_map{sn}, default => undef);

    die unless defined($givenname) && length($givenname) && defined($sn) && length($sn);

    return [{raw => sprintf('%s %s', $givenname, $sn)}];
}

sub _discover {
    my ($pkg, $base, %opts) = @_;
    my @info;

    foreach my $path (values %_map) {
        push(@info, {
                loadpath => _LOAD_PATH_GLOBAL,
                path => $path,
                loader => \&_load,
            });
    }

    {
        my $fullname = User::Information::Path->new([qw(libreoffice aggregate fullname)]);
        push(@info, {
                loadpath => $fullname,
                path => $fullname,
                loader => \&_load_fullname,
            });
    }

    return @info;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

User::Information::Source::LibreOffice - generic module for extracting information from user accounts

=head1 VERSION

version v0.06

=head1 SYNOPSIS

    use User::Information::Source::LibreOffice;

This is a provider using LibreOffice.

=head1 AUTHOR

Philipp Schafft <lion@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2025-2026 by Philipp Schafft <lion@cpan.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
