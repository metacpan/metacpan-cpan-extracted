#!/usr/bin/env perl
package Git::ReleaseDiffs;

use strict;
use warnings;

use Archive::Tar;
use Cwd qw(abs_path getcwd);
use English qw(-no_match_vars);
use version;

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(
  qw(repo last_tag from_tag to_tag diffs diff_list status repo_path release_version base_tree target_tree));

caller or exit __PACKAGE__->main;

########################################################################
sub _tag_commit {
########################################################################
  my ( $self, $tag ) = @_;

  my $ref = eval { Git::Raw::Reference->lookup( "refs/tags/$tag", $self->get_repo ) };

  die "ERROR: Release tag '$tag' does not exist.\n"
    if !$ref;

  my $commit = eval { $ref->peel('commit') };

  die "ERROR: Release tag '$tag' does not refer to a commit.\n"
    if !$commit;

  return $commit;
}

########################################################################
sub _last_tag {
########################################################################
  my ( $self, $commit ) = @_;

  my $repo   = $self->get_repo;
  my $target = $self->get_to_tag;
  my @tags;

  foreach my $ref ( $repo->refs ) {
    my ($tag) = $ref->name =~ m{\Arefs/tags/(v?\d+[.]\d+[.]\d+)\z}xsm;

    next
      if !defined $tag;

    if ( defined $target ) {
      next
        if $tag eq $target;

      next
        if $target =~ /\Av?\d+[.]\d+[.]\d+\z/xsm
        && version->parse($tag) >= version->parse($target);
    }

    my $ancestor = eval { $ref->peel('commit') };

    next
      if !$ancestor;

    next
      if $ancestor->id ne $commit->id
      && !Git::Raw::Graph->is_descendant_of( $repo, $commit, $ancestor );

    push @tags, $tag;
  }

  @tags = reverse sort { version->parse($a) <=> version->parse($b) } @tags;

  return $tags[0];
}

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  eval { require Git::Raw; 1; }
    or die "ERROR: Git::Raw is not installed.\n";

  my $options = ref $args[0] ? { %{ $args[0] } } : {@args};

  $options->{repo_path} //= getcwd;

  die "ERROR: directory not found\n"
    if !-d $options->{repo_path};

  $options->{repo_path} = abs_path( $options->{repo_path} );

  my $self = $class->SUPER::new($options);

  my $repo = eval { Git::Raw::Repository->discover( $self->get_repo_path ) };

  die sprintf "ERROR: not a git repository (%s)\n", $self->get_repo_path
    if !$repo || $repo->is_bare;

  $self->set_repo($repo);
  $self->set_repo_path( abs_path( $repo->workdir ) );

  my $to_tag        = $self->get_to_tag;
  my $target_commit = defined $to_tag ? $self->_tag_commit($to_tag) : $repo->head->peel('commit');

  my $from_tag = $self->get_from_tag // $self->get_last_tag // $ENV{LAST_TAG} // $self->_last_tag($target_commit);

  die "ERROR: no previous release tag found; specify from_tag\n"
    if !defined $from_tag;

  $self->set_from_tag($from_tag);
  $self->set_last_tag($from_tag);
  $self->set_base_tree( $self->_tag_commit($from_tag)->tree );

  # Capture the index or tagged tree once. Subsequent working tree or
  # index changes cannot affect the release artifacts.
  if ( defined $to_tag ) {
    $self->set_target_tree( $target_commit->tree );
  }
  else {
    my $index = $repo->index;
    $index->read(1);
    $self->set_target_tree( $index->write_tree );
  }

  if ( !defined $self->get_release_version ) {
    my $release_version = $self->snapshot_file('VERSION');

    die "ERROR: could not determine release version from selected snapshot\n"
      if !defined $release_version || !length $release_version;

    chomp $release_version;
    $self->set_release_version($release_version);
  }

  die "ERROR: invalid release version\n"
    if $self->get_release_version !~ /\A\d+[.]\d+[.]\d+\z/xsm;

  $self->_diffs;

  return $self;
}

########################################################################
sub snapshot_file {
########################################################################
  my ( $self, $path ) = @_;

  my $entry = $self->get_target_tree->entry_bypath($path);

  return
    if !$entry || $entry->type != Git::Raw::Object::BLOB();

  return $entry->object->content;
}

########################################################################
sub _diffs {
########################################################################
  my ($self) = @_;

  my $diff = $self->get_base_tree->diff(
    { tree  => $self->get_target_tree,
      flags => { include_typechange => 1 },
    }
  );

  $diff->find_similar( { flags => { renames => 1 } } );

  $self->set_diffs( $diff->buffer('patch') // q{} );

  # Format status and the surviving paths from the same deltas.
  # Preserve the rename similarity score in the status artifact.
  my %status_codes = (
    added       => 'A',
    copied      => 'C',
    deleted     => 'D',
    modified    => 'M',
    renamed     => 'R',
    type_change => 'T',
  );

  my ( @files, @status );

  foreach my $delta ( $diff->deltas ) {
    my $code = $status_codes{ $delta->status };

    next
      if !defined $code;

    my $path = $code eq 'D' ? $delta->old_file->path : $delta->new_file->path;

    if ( $code eq 'R' || $code eq 'C' ) {
      push @status, sprintf "%s%03d\t%s\t%s\n", $code, $delta->similarity, $delta->old_file->path, $path;
    }
    else {
      push @status, sprintf "%s\t%s\n", $code, $path;
    }

    if ( $code ne 'D' ) {
      push @files, $path;
    }
  }

  $self->set_status( join q{}, @status );
  $self->set_diff_list( \@files );

  return;
}

########################################################################
sub _write_artifact {
########################################################################
  my ( $self, $extension, $content ) = @_;

  my $file = sprintf 'release-%s.%s', $self->get_release_version, $extension;

  open my $fh, '>:raw', $file
    or die "ERROR: could not open $file for writing: $OS_ERROR\n";

  print {$fh} $content;

  close $fh
    or die "ERROR: could not close $file: $OS_ERROR\n";

  return $file;
}

########################################################################
sub write_status {
########################################################################
  my ($self) = @_;

  return $self->_write_artifact( 'status', $self->get_status );
}

########################################################################
sub write_diffs {
########################################################################
  my ($self) = @_;

  return $self->_write_artifact( 'diffs', $self->get_diffs );
}

########################################################################
sub write_list {
########################################################################
  my ($self) = @_;

  return $self->_write_artifact( 'lst', join q{}, map {"$_\n"} @{ $self->get_diff_list } );
}

########################################################################
sub write_tarball {
########################################################################
  my ($self) = @_;

  my $prefix  = sprintf 'release-%s', $self->get_release_version;
  my $tarball = "$prefix.tar.gz";
  my $tar     = Archive::Tar->new;

  foreach my $file ( @{ $self->get_diff_list } ) {
    my $entry = $self->get_target_tree->entry_bypath($file);

    if ( $entry->type != Git::Raw::Object::BLOB() ) {
      warn "WARNING: $file has no file content (Git submodule), skipping archive entry\n";
      next;
    }

    my $content = $self->snapshot_file($file);
    my %options = ( mode => $entry->file_mode & oct '0777' );

    if ( $entry->file_mode == oct '120000' ) {
      %options = ( type => Archive::Tar::Constant::SYMLINK(), linkname => $content, mode => oct '0777' );
      $content = q{};
    }

    $tar->add_data( "$prefix/$file", $content, \%options )
      or die "ERROR: could not add $file to $tarball\n";
  }

  $tar->write( $tarball, COMPRESS_GZIP )
    or die "ERROR: could not write $tarball\n";

  return $tarball;
}

########################################################################
sub main {
########################################################################

  my $repo_path = shift @ARGV;

  my $release = Git::ReleaseDiffs->new( repo_path => $repo_path );

  my $diffs   = $release->write_diffs;
  my $list    = $release->write_list;
  my $status  = $release->write_status;
  my $tarball = $release->write_tarball;

  printf "wrote: %s\n", $_ for ( $diffs, $list, $status, $tarball );

  return 0;
}

1;

__END__

=pod

=head1 NAME

Git::ReleaseDiffs - Generate consistent release comparison artifacts

=head1 SYNOPSIS

  my $release = Git::ReleaseDiffs->new(
    release_version => '2.8.0',
    from_tag        => '2.7.1',
    to_tag          => '2.8.0',
  );

  $release->write_diffs;
  $release->write_list;
  $release->write_status;
  $release->write_tarball;

=head1 DESCRIPTION

Without C<to_tag>, the target is a snapshot of the staged index.
With C<to_tag>, the target is the tree of that tag. The repository
need not be checked out at the target. C<from_tag> selects the baseline
and overrides C<LAST_TAG>; otherwise the highest reachable numeric
release tag is used (preceding the target version for a historical
numeric tag).

C<release_version> labels the output files and defaults to the
selected tree's F<VERSION> file. All four artifacts compare or read
the same two trees. Status and diffs include deletions; the listing
and archive contain surviving changed paths. Git submodules have no
file blob and are omitted from the archive.

Git::Raw is loaded when constructing a release comparison. Both explicit
release tags must refer to commits; invalid tags are rejected before any
release artifacts are written.

C<snapshot_file($path)> reads a blob from the captured target tree,
or returns undef when no such blob exists.

=cut
