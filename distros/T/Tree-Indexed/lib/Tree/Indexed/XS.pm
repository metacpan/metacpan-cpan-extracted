package Tree::Indexed::XS;

use strict;
use warnings;
require XSLoader;

our $VERSION = '1.00';
XSLoader::load(__PACKAGE__, $VERSION);

sub root { 1 }

# Iterative pre/post-order walk, same contract as Tree::Indexed::PP::traverse
sub traverse {
    my ($self, $root_idx, $pre_func, $post_func) = @_;
    $self->depth($root_idx);    # dies on an invalid id, like PP
    my @stack = ([int($root_idx), 0]);
    while (@stack) {
        my ($idx, $stage) = @{ pop @stack };
        my $func = $stage ? $post_func : $pre_func;
        if ($func) {
            my $res = $func->($idx);
            return if ($res // '') eq 'ABORT';
        }
        next if $stage;
        push @stack, [$idx, 1], map { [$_, 0] } reverse $self->children($idx);
    }
    return;
}

1;

__END__

=encoding utf8

=head1 NAME

Tree::Indexed::XS - C backend, compiled during installation of Tree::Indexed

=head1 SYNOPSIS

    use Tree::Indexed;
    my $tree = Tree::Indexed->new(backend => 'xs');

=head1 DESCRIPTION

Do not load this module directly; use L<Tree::Indexed>, which also documents
all methods. Both backends behave the same.

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Milan Chrobok.

This is free software. You can redistribute it and/or modify it under either of
the following, at your option: the same terms as Perl 5 itself, or the GNU
General Public License, version 3 or any later version. See the F<LICENSE> file.

=cut
