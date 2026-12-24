package App::perlc::Plugin::SortMostUsed;

use strict;
use warnings;

use parent 'App::perlc::Plugin';

# Packages with the most direct users first, so a broken core package fails on
# its own, ahead of the packages that load it.  Also the example of an order
# worked out over the whole list in on_build_sort_setup.

# Below IsolatedNamespace, as isolation is a requirement; above the default
sub build_sort_priority {
    return 50;
}

# Count of distinct listed packages using each, found by regex in each file's
# source; a use it misses only changes the order
sub on_build_sort_setup {
    my $self = shift;

    my @relative_files = $self->build->relative_files;

    my %user_count_for_pkg = map { $_->pkg => 0 } @relative_files;

    for my $relative_file (@relative_files) {
        my $full_path = $relative_file->full_path;

        open my $fh, '<', $full_path or die "Could not read $full_path: $!\n";
        my $source = do { local $/ = undef; <$fh> };
        close $fh or die "Could not read $full_path: $!\n";

        # Code only: no POD, nothing after __END__ or __DATA__
        $source =~ s/^ __(?:END|DATA)__ \b .*//msx;
        $source =~ s/^ =[a-zA-Z] .*? (?: ^=cut \b [^\n]* | \z )//msgx;

        # Every name in each use, require, use parent, use base, extends or
        # with statement; only listed packages count, so the rest, such as
        # parent, qw or an import list, falls away
        my %is_used_pkg;

        while ( $source =~ /^ \s* (?:use|require|extends|with) \s+ ([^;]*)/mgx ) {
            my $statement = $1;

            for my $name ( $statement =~ /([A-Za-z_] \w* (?: :: \w+ )*)/gx ) {
                if ( exists $user_count_for_pkg{$name} && $name ne $relative_file->pkg ) {
                    $is_used_pkg{$name} = 1;
                }
            }
        }

        for my $used_pkg ( keys %is_used_pkg ) {
            $user_count_for_pkg{$used_pkg}++;
        }
    }

    $self->{user_count_for_pkg} = \%user_count_for_pkg;

    return;
}

# More users first; equal counts left to lower priorities
sub on_build_sort {
    my ( $self, $relative_file_a, $relative_file_b ) = @_;

    my $user_count_for_pkg = $self->{user_count_for_pkg};

    my $most_used_cmp = $user_count_for_pkg->{ $relative_file_b->pkg } <=> $user_count_for_pkg->{ $relative_file_a->pkg };

    return $most_used_cmp;
}

1;

__END__

=head1 NAME

App::perlc::Plugin::SortMostUsed - Compile check the packages with the most users first

=head1 SYNOPSIS

    perlc --plugin App::perlc::Plugin::SortMostUsed
    perlc config add --plugin App::perlc::Plugin::SortMostUsed

=head1 DESCRIPTION

This plugin compile checks the packages used by the most other packages first, so that a failure in a core package comes first, with a short stack trace.

A package's count is the number of packages being checked whose source names it in a C<use>, C<require>, C<use parent>, C<use base>, or Moose's C<extends> or C<with>.  Packages with the same count are left to any sort plugin with a lower build_sort_priority, then to perlc's natural sort.  Its build_sort_priority is 50, below --isolated-namespace, so isolated namespaces still come last.

=head1 CAVEATS

Only direct users are counted.  A core package used by a few mid-level packages, which everything else uses, has a low count, and may come after the packages that load it.

The source is read with a regex, not compiled, so a package loaded at runtime, such as by a string C<require> or a class name in a variable, is not counted, and a statement inside a heredoc may be.  Either only changes the order.

=head1 SEE ALSO

L<App::perlc::Plugin>, L<perlc>

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perlc/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perlc/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perlc>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
