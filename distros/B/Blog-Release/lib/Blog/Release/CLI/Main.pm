package Blog::Release::CLI::Main;
our $VERSION = '0.001';
# ABSTRACT: Blog release management tool

use Moo;
use namespace::autoclean;
use utf8;

with 'YA::CLI::ActionRole';

sub action    { 'main' }
sub usage_pod { 1 }

sub run {
  my $self = shift;
  my $h    = $self->as_help(2);
  return $h->run;
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Main - Blog release management tool

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  blog-release <command> [options]

  blog-release validate [files...]
  blog-release schedule
  blog-release lingua
  blog-release publish

=head1 DESCRIPTION

Command-line tool for managing blog post releases, validation, scheduling,
and deployment.

=head1 COMMANDS

=over 4

=item lingua

Automatically add tags and keywords to blogposts

=item validate

Validate blog posts for required fields, constraints, and queue limits.
Exit codes: 0=clean, 1=threshold warnings, 2=errors.

=item schedule

Process article scheduling and auto-release. Updates lastmod for
changed posts, handles auto-release on scheduled days, and processes
manual publish queue.

=item publish

Deploy to Netlify and notify search engines. Generates filemap, uploads
changed files, updates sitemap, and sends IndexNow notifications.

=back

=head1 EXAMPLES

  # Validate publish queue
  blog-release validate

  # Validate specific files
  blog-release validate content/article/*.md

  # Process today's schedule
  blog-release schedule

  # Deploy changes
  blog-release publish

=head1 SEE ALSO

Run C<blog-release E<lt>commandE<gt> --help> for detailed command documentation.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
