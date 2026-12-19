package Dist::Zilla::Plugin::Author::HAYOBAAN::CheckPerlTidy;
use strict;
use warnings;

# ABSTRACT: Check that the Perl code is laid out as perltidy lays it out
our $VERSION = '0.017'; # VERSION

use Moose;
with 'Dist::Zilla::Role::TestRunner', 'Dist::Zilla::Role::PrereqSource';

use File::Find qw(find);
use Path::Tiny qw(path);

# The root directory of the distribution, as an absolute path. The root of Dist::Zilla can be
# relative, such as '.', while the tests run in the build directory. So the path is made absolute
# when the plugin is created, in the directory dzil runs in.
has _root => (
  is       => 'ro',
  isa      => 'Path::Tiny',
  init_arg => undef,
  writer   => '_set_root',
);

sub BUILD {
  my $self = shift;

  $self->_set_root(path($self->zilla->root)->absolute);
  return;
}

sub test {
  my $self = shift;

  if (!eval { require Perl::Tidy; 1 }) {
    $self->log('Perl::Tidy is not installed, so the layout is not checked');
    return;
  }
  my $root = $self->_root;
  my $profile = _profile($root);
  if (!defined $profile) {
    $self->log('No perltidy profile (.perltidyrc) found, so the layout is not checked');
    return;
  }

  my @untidy;
  for my $file (_perl_files($root)) {
    # Windows line endings (CRLF) count as LF, so a Windows checkout gives the same result
    my $source = $root->child($file)->slurp_raw =~ s/\r\n/\n/gr;
    my $tidied = '';
    my $failed = Perl::Tidy::perltidy(
      source      => \$source,
      destination => \$tidied,
      perltidyrc  => "$profile",
      argv        => '',
      stderr      => \my $errors,
      errorfile   => \my $error_file,
    );
    $self->log_fatal("perltidy can't lay out $file: " . ($errors // $error_file // 'unknown error'))
        if $failed;
    next if $tidied eq $source;
    $self->log("$file isn't tidy. " . _first_change($source, $tidied));
    push @untidy, $file;
  }
  $self->log_fatal("Not laid out as perltidy lays it out. In $root, lay them out with:\n"
        . "  perltidy -b -bext='/' @untidy")
      if @untidy;
  $self->log('The Perl code is laid out as perltidy lays it out');
  return;
}

sub register_prereqs {
  my $self = shift;

  return $self->zilla->register_prereqs(
    {
      type  => 'requires',
      phase => 'develop',
    },
    'Perl::Tidy' => '0',
  );
}

# The profile perltidy uses in the root directory, in the order perltidy looks for it, or undef when
# there is none
sub _profile {
  my ($root) = @_;

  my @candidates = (
    $root->child('.perltidyrc'),
    defined $ENV{PERLTIDY} ? path($ENV{PERLTIDY}) : (),
    defined $ENV{HOME} ? path($ENV{HOME})->child('.perltidyrc') : (),
  );
  my ($profile) = grep { $_->is_file } @candidates;
  return $profile;
}

# The Perl files of the distribution, relative to its root: the modules in lib, the scripts in bin
# and script, and the tests in t and xt
sub _perl_files {
  my ($root) = @_;

  my @files;
  for my $dir (qw(lib bin script t xt)) {
    next if !$root->child($dir)->is_dir;
    find(
      {
        no_chdir => 1,
        wanted   => sub {
          return if !-f || -l;
          my $file = path($_)->relative($root)->stringify;
          push @files, $file if _is_perl_file($file, $_);
        },
      },
      $root->child($dir)->stringify
    );
  }
  @files = sort @files;
  return @files;
}

# Whether the file is a module, a test, or a script with a Perl shebang line
sub _is_perl_file {
  my ($file, $path) = @_;

  return $file =~ /\.pm$/ if $file =~ m{^lib/};
  return $file =~ /\.(?:t|pm)$/ if $file =~ m{^t/};
  return $file =~ /\.t$/ if $file =~ m{^xt/};
  open my $fh, '<', $path or return 0;
  my $first_line = <$fh> // '';
  close $fh;
  return $first_line =~ /^#!.*perl/;
}

# Describes the first line that differs between the content and its tidied version
sub _first_change {
  my ($content, $tidied) = @_;

  my @old = split /\n/, $content, -1;
  my @new = split /\n/, $tidied, -1;
  my $line = 0;
  $line++ while $line < @old && $line < @new && $old[$line] eq $new[$line];
  return sprintf(
    "Line %d is: %s\nperltidy makes it: %s",
    $line + 1,
    $old[$line] // '(end of file)',
    $new[$line] // '(end of file)'
  );
}

#pod =pod
#pod
#pod =head1 USAGE
#pod
#pod Add the following to your F<dist.ini>:
#pod
#pod   [Author::HAYOBAAN::CheckPerlTidy]
#pod
#pod =head1 DESCRIPTION
#pod
#pod Checks that the Perl code of the distribution is laid out as perltidy lays it out. It runs with the
#pod tests, as part of C<dzil test> and C<dzil release>. The test fails when perltidy would change a
#pod file. It names each such file, with the first line that changes. At the end it shows the command
#pod that lays them all out: C<perltidy -b -bext='/'>, followed by the files.
#pod
#pod The check reads the files in the root directory of the distribution, not the built ones. The build
#pod changes them, e.g. with the version and the POD that Pod::Weaver writes. It checks these files:
#pod
#pod =for :list
#pod * the modules in F<lib>;
#pod * the scripts with a Perl shebang line in F<bin> and F<script>;
#pod * the F<.t> and F<.pm> files in F<t>, and the F<.t> files in F<xt>.
#pod
#pod The check uses the profile that perltidy itself would use, so the first of these:
#pod
#pod =for :list
#pod * F<.perltidyrc> in the root directory of the distribution;
#pod * the file that C<PERLTIDY> names;
#pod * F<~/.perltidyrc>.
#pod
#pod Without a profile, or without L<Perl::Tidy>, the check is skipped. Perltidy's default layout is
#pod nobody's style.
#pod
#pod A distribution can have its own copy of the profile, so that contributors lay out its code the same
#pod way, also when they have a F<~/.perltidyrc> of their own.
#pod
#pod =head1 SEE ALSO
#pod
#pod =for :list
#pod * L<Perl::Tidy> and its command L<perltidy>
#pod
#pod =cut

#pod =for Pod::Coverage BUILD test register_prereqs
#pod
#pod =cut

__PACKAGE__->meta->make_immutable;
no Moose;
1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::Plugin::Author::HAYOBAAN::CheckPerlTidy - Check that the Perl code is laid out as perltidy lays it out

=head1 VERSION

version 0.017

=head1 DESCRIPTION

Checks that the Perl code of the distribution is laid out as perltidy lays it out. It runs with the
tests, as part of C<dzil test> and C<dzil release>. The test fails when perltidy would change a
file. It names each such file, with the first line that changes. At the end it shows the command
that lays them all out: C<perltidy -b -bext='/'>, followed by the files.

The check reads the files in the root directory of the distribution, not the built ones. The build
changes them, e.g. with the version and the POD that Pod::Weaver writes. It checks these files:

=over 4

=item *

the modules in F<lib>;

=item *

the scripts with a Perl shebang line in F<bin> and F<script>;

=item *

the F<.t> and F<.pm> files in F<t>, and the F<.t> files in F<xt>.

=back

The check uses the profile that perltidy itself would use, so the first of these:

=over 4

=item *

F<.perltidyrc> in the root directory of the distribution;

=item *

the file that C<PERLTIDY> names;

=item *

F<~/.perltidyrc>.

=back

Without a profile, or without L<Perl::Tidy>, the check is skipped. Perltidy's default layout is
nobody's style.

A distribution can have its own copy of the profile, so that contributors lay out its code the same
way, also when they have a F<~/.perltidyrc> of their own.

=head1 USAGE

Add the following to your F<dist.ini>:

  [Author::HAYOBAAN::CheckPerlTidy]

=for Pod::Coverage BUILD test register_prereqs

=head1 BUGS

Please report any bugs or feature requests on the bugtracker
L<website|https://github.com/HayoBaan/Dist-Zilla-PluginBundle-Author-HAYOBAAN/issues>.

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 SEE ALSO

=over 4

=item *

L<Perl::Tidy> and its command L<perltidy>

=back

=head1 AUTHOR

Hayo Baan (it at hayobaan.nl)

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014–2026 by Hayo Baan.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
