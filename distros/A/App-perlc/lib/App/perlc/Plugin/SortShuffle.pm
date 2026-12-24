package App::perlc::Plugin::SortShuffle;

use strict;
use warnings;

use parent 'App::perlc::Plugin';

# Packages in a seeded random order, to find one that compiles only because a
# package checked before it loaded what it uses.  Each config a seed; the last
# given wins, so one on the command line overrides a saved one.

# Largest seed srand tells apart: it wraps at 2**32
my $MAX_SEED = 4_294_967_295;

# Validated as each added, so a bad seed fails before generated script built
sub build_add_config {
    my ( $self, $seed ) = @_;

    if ( $seed !~ /\A\d+\z/ || $seed > $MAX_SEED ) {
        $self->throw_usage_error("--plugin @{[ ref $self ]}=$seed: the seed must be a whole number from 0 to $MAX_SEED");
    }

    return $self->SUPER::build_add_config($seed);
}

# Last of all, as a shuffle never finds two packages equal: any sort plugin
# below it, and natural sort, are never reached
sub build_sort_priority {
    return -50;
}

# Position of each package, from a Fisher-Yates shuffle of the packages sorted
# by name, so a seed gives the same order whatever order they came in.  Seed
# printed when picked here, to repeat the order.
sub on_build_sort_setup {
    my $self = shift;

    my $given_seed = $self->config->[-1];

    if ( defined $given_seed ) {
        srand $given_seed;
    } else {
        # Not srand's own pick: from Perl 5.44 it can be past $MAX_SEED
        my $picked_seed = int rand( $MAX_SEED + 1 );
        srand $picked_seed;

        print "SortShuffle seed $picked_seed.  Repeat this order with --plugin @{[ ref $self ]}=$picked_seed\n\n";
    }

    my @shuffled_relative_files = sort { $a->pkg cmp $b->pkg } $self->build->relative_files;

    for my $i ( reverse 1 .. $#shuffled_relative_files ) {
        my $j = int rand( $i + 1 );

        @shuffled_relative_files[ $i, $j ] = @shuffled_relative_files[ $j, $i ];
    }

    $self->{position_for_pkg} = { map { $shuffled_relative_files[$_]->pkg => $_ } 0 .. $#shuffled_relative_files };

    return;
}

sub on_build_sort {
    my ( $self, $relative_file_a, $relative_file_b ) = @_;

    my $position_for_pkg = $self->{position_for_pkg};

    my $shuffled_cmp = $position_for_pkg->{ $relative_file_a->pkg } <=> $position_for_pkg->{ $relative_file_b->pkg };

    return $shuffled_cmp;
}

1;

__END__

=head1 NAME

App::perlc::Plugin::SortShuffle - Compile check the packages in a seeded random order

=head1 SYNOPSIS

    perlc --plugin App::perlc::Plugin::SortShuffle

Repeat an order with the seed it printed:

    perlc --plugin App::perlc::Plugin::SortShuffle=2893467009

=head1 DESCRIPTION

This plugin compile checks the packages in a random order, to find a package that compiles only because one checked before it loaded what it uses.  Each run picks a seed and prints it to STDOUT before the compile check starts.

Moose is one case: a string type name, such as C<isa =E<gt> 'PositiveInt'>, means the type a types library defines only when that library is already loaded; otherwise Moose quietly makes it a class type.

=head1 CONFIGURATION

The configuration is the seed, a whole number from 0 to 4294967295.  With a seed, the order is the same on each run, and nothing is printed.  Given more than one seed, such as a saved one and one on the command line, the plugin uses the last.

On Perl 5.20 and later, a seed gives the same order on every platform; before 5.20, only with the same Perl on the same machine.  The order also depends on which packages are checked, so adding, removing or ignoring one changes the order a seed gives.

=head1 WITH OTHER SORT PLUGINS

Its build_sort_priority is -50, below the default of 0, so it only orders what every other sort plugin leaves equal, and perlc's natural sort is never reached.  With L<App::perlc::Plugin::SortMostUsed>, packages with the same count of users are shuffled.  --isolated-namespace still checks isolated namespaces last.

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
