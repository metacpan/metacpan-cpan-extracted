package Perlier::Tree;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

our $VERSION = '1.3.1';

use XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

# A tree owns its TSTree: a copy in a new thread would free it twice
sub CLONE_SKIP {
  1;
}
sub Perlier::Tree::Node::CLONE_SKIP {
  1;
}

1;

__END__

=head1 NAME

Perlier::Tree - tree-sitter-perl syntax trees

=head1 SYNOPSIS

  my $tree = Perlier::Tree->parse($text);
  my $root = $tree->root_node;
  say $_->type for $root->child_nodes;

=head1 DESCRIPTION

Parses Perl with the tree-sitter runtime and the tree-sitter-perl grammar,
both built into this module. C<parse> takes characters; positions are in
characters, rows and columns count from 0.

Node methods: C<type>, C<is_named>, C<is_missing>, C<has_error> (it or a
node below is an error or missing), C<child_count>,
C<child_nodes>, C<parent> (undef for the root), C<tree>, C<text>,
C<start_char>, C<end_char>, C<start_row>, C<end_row>, C<start_column>,
C<end_column>.

=cut
