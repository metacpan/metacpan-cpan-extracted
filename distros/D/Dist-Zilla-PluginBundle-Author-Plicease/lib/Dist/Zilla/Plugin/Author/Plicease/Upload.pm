package Dist::Zilla::Plugin::Author::Plicease::Upload 2.83 {

  use 5.024;
  use Moose;
  use Path::Tiny ();

  # ABSTRACT: Upload a dist to CPAN, GitHub or a local release directory


  extends 'Dist::Zilla::Plugin::UploadToCPAN';

  has cpan => (
    is      => 'ro',
    lazy    => 1,
    default => sub { $_[0]->github ? 0 : 1 },
  );

  has url => (
    is      => 'ro',
    default => sub { 'http://dist.wdlabs.com/' },
  );

  has github => (
    is      => 'ro',
    default => sub { 0 },
  );

  has github_tag_format => (
    is      => 'ro',
    default => sub { '%v' },
  );

  has github_repo => (
    is  => 'ro',
    isa => 'Maybe[Str]',
  );

  sub BUILD
  {
    my($self) = @_;
    die "[@{[ $self->plugin_name ]}] only one of github or cpan may be enabled"
      if $self->github && $self->cpan;
  }

  around before_release => sub {
    my $orig = shift;
    my $self = shift;

    # don't check username / password here
    # do it during release

    $self->_require_github_actions if $self->github;
  };

  sub _require_github_actions
  {
    my($self) = @_;
    $self->log_fatal("github = 1 can only be used when running in a GitHub Actions workflow (GITHUB_ACTIONS is not set)")
      unless ($ENV{GITHUB_ACTIONS} // '') eq 'true';
  }

  around release => sub {
    my $orig = shift;
    my $self = shift;
    my($archive) = @_;

    my($local_release_dir) = grep { -d } map { Path::Tiny->new($_) } qw( ~/www/dist.wdlabs.com/docs ~/dev/site-dist/docs );

    my @cmd;

    if($self->github)
    {
      $self->_require_github_actions;

      my $tag = $self->github_tag_format;
      my $version = $self->zilla->version;
      $tag =~ s/%v/$version/g;

      my @gh = ('gh', 'release', 'upload', $tag, "$archive", '--clobber');
      push @gh, '--repo', $self->github_repo if defined $self->github_repo;

      $self->zilla->log("% @gh");
      my $status = system @gh;
      if($status != 0)
      {
        $self->zilla->log("error attaching to GitHub release $tag: " . ($status == -1 ? "$!" : "exited with status " . ($? >> 8)));
        $self->zilla->log("you will have to manually attach the dist to the release");
      }
      else
      {
        $self->zilla->log("attached $archive to GitHub release $tag");
      }
      return;
    }

    if($self->cpan && $self->zilla->chrome->prompt_yn("upload to CPAN?"))
    {
      eval {
        die "no username" unless length $self->username;
        die "no password" unless length $self->password;
        $self->$orig(@_);
      };
      if(my $error = $@)
      {
        $self->zilla->log("error uploading to cpan: $error");
        $self->zilla->log("you will have to manually upload the dist");
      }
      return;
    }
    elsif(defined $local_release_dir)
    {
      @cmd = ('cp', $archive, "$local_release_dir");
    }
    else
    {
      $self->zilla->log("no release process available, upload tarball manually");
      return;
    }

    {
      $self->zilla->log("% @cmd");
      eval {
        system @cmd;
        die "failed to execute: $!\n" if $? == -1;
        die "exited with status @{[ $? >> 8 ]}\n" if $?;
      };
      if(my $error = $@)
      {
        $self->zilla->log("NOTE COPY FAILED: $error");
        $self->zilla->log("manual upload will be required");
      }
      else
      {
        $self->zilla->log("don't forget to commit and push $local_release_dir");
        $self->zilla->log("download URL: " . $self->url . "$archive");
      }
    }

    return;
  };

  __PACKAGE__->meta->make_immutable;

}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::Plugin::Author::Plicease::Upload - Upload a dist to CPAN, GitHub or a local release directory

=head1 VERSION

version 2.83

=head1 SYNOPSIS

 [Author::Plicease::Upload]
 cpan = 1

Attach the tarball to an existing GitHub release instead:

 [Author::Plicease::Upload]
 github = 1

=head1 DESCRIPTION

This works similar to L<Dist::Zilla::Plugin::UploadToCPAN>.  Except:

=over 4

=item Non fatal

It doesn't die if the upload does not succeed.  In my work flow I usually
just upload the tarball manually when the upload fails.  Sometimes I also
want to do the release step when I am not connected to the Internet.

=item Asks first

If C<cpan> is set to a true value, ask first before uploading to CPAN.
Sometimes and for some dists I instead commit it to a GitHub pages website
for internal use.  If C<cpan> is set to a false value or if you deny
uploading to CPAN, the dist will be copied into the usual place where
the aforementioned GitHub pages repository is checked out
(C<~/www/dist.wdlabs.com/docs> if it exists, otherwise
C<~/dev/site-dist/docs>).  If neither exists, a warning is logged
and the tarball will need to be uploaded manually.

=item GitHub releases

If C<github> is set to a true value, the tarball is attached to the GitHub
release for this version (using the C<gh> command line tool) instead of being
uploaded to CPAN or copied to a local release directory.  The release (and
its tag) must already exist, for example because a CI workflow created it
for the merge commit.  C<github> and C<cpan> are mutually exclusive, and nothing is asked
interactively, so this is suitable for non-interactive use.

=back

Basically just some personal preferences, you can and probably should
replace this with C<[UploadToCPAN]> if you are taking over a dist.

=head1 OPTIONS

=head2 cpan

Either C<1> or C<0>.  Set to C<0> and dist will not be uploaded to CPAN
on release.  Defaults to C<1>, unless L</github> is true, in which case it
defaults to C<0>.  It is an error to enable both C<cpan> and C<github>.

=head2 github

Either C<1> or C<0> (default C<0>).  If true, attach the tarball to the
GitHub release named by L</github_tag_format> using C<gh release upload>,
and do not upload to CPAN or copy to a local release directory.  This is
only allowed when running inside a GitHub Actions workflow (C<GITHUB_ACTIONS>
is C<true>); anywhere else the release dies before doing anything, so a
local C<dzil release> cannot attach a tarball by accident.  C<gh>
must be installed and authenticated (for example via C<GH_TOKEN>).  Mutually exclusive with L</cpan>.  A failure of
C<gh> itself is logged but is not fatal.  An existing asset
with the same name is replaced.

=head2 github_tag_format

The name of the release tag to attach to.  C<%v> is replaced by the dist
version.  Default is C<%v>.

=head2 github_repo

Optional C<OWNER/REPO> passed to C<gh> as C<--repo>.  By default C<gh>
works out the repository from the current directory.

=head2 url

Base web URL if CPAN upload is disabled.

=head1 SEE ALSO

=over 4

=item L<Dist::Zilla>

=item L<Dist::Zilla::PluginBundle::Author::Plicease>

=back

=head1 AUTHOR

Graham Ollis <plicease@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2012-2024 by Graham Ollis.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
