package Blog::Release::CLI;
our $VERSION = '0.001';
# ABSTRACT: Command-line interface for blog release management

use Moo;
use namespace::autoclean;

extends 'YA::CLI';

sub exclude_search_path {
  return ['Blog::Release::CLI::Role::Base'];
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI - Command-line interface for blog release management

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release validate [files...]
  blog-release schedule [options]
  blog-release publish [options]

=head1 DESCRIPTION

CLI framework for managing blog post releases, validation, and deployment.

=head1 SUBCOMMANDS

=over 4

=item validate

Validate blog posts for required fields and constraints

=item schedule

Process article scheduling and auto-release

=item publish

Deploy to Netlify and notify search engines

=back

=head1 SEE ALSO

L<Blog::Release::CLI::Validate>
L<Blog::Release::CLI::Schedule>
L<Blog::Release::CLI::Publish>

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
