package Blog::Release::FileMap;
our $VERSION = '0.001';
# ABSTRACT: Track build directory changes via filemap checksum

use Object::Pad;
use Digest::SHA qw(sha1_hex);
use Digest::MD5 qw(md5_hex);
use File::Find;
use File::Slurp qw(read_file write_file);

class Blog::Release::FileMap {
  field $config : param;
  field $builddir;
  field $mapfile;
  field $checksumfile;

  ADJUST {
    $builddir     = $config->builddir;
    $mapfile      = $config->filemap;
    $checksumfile = "$mapfile.checksum";
  }

  method generate() {
    my %file_map;

    return unless -d $builddir;

    find(
      sub {

        return unless -f $_;

        my $path = $File::Find::name;
        if (-f $_) {
          open my $fh, '<', $_ or croak("Unable to open $path");
          binmode $fh;
          my $content = do { local $/; <$fh> };
          close $fh;

          my $sha = sha1_hex($content);
          $file_map{$path} = $sha;
        }
      },
      $builddir
    );

    my @lines = map { "$file_map{$_}  $_" } sort keys %file_map;
    write_file($mapfile, join("\n", @lines) . "\n");
  }

  method has_changes() {
    my $old_checksum;
    if (-f $mapfile) {
      $old_checksum = md5_hex(read_file($mapfile));
    }

    $self->generate();

    return 1 unless defined $old_checksum;

    my $new_checksum = md5_hex(read_file($mapfile));
    return $old_checksum ne $new_checksum;
  }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::FileMap - Track build directory changes via filemap checksum

=head1 VERSION

version 0.001

=head1 SYNOPSIS

  use Blog::Release::FileMap;

  my $filemap = Blog::Release::FileMap->new(config => $config);

  # Check if build changed
  if ($filemap->has_changes()) {
    # Deploy
  }

=head1 DESCRIPTION

Blog::Release::FileMap generates SHA1 checksums for all files in the build
directory, writes them to a filemap, then MD5s the filemap itself to detect
if anything changed since last build.

=head1 METHODS

=head2 new(%params)

  my $filemap = Blog::Release::FileMap->new(config => $config);

Creates a new FileMap.

=head2 generate()

Scans the build directory, generates SHA1 checksums for all files,
and writes the filemap to disk.

=head2 has_changes()

Returns true if the build directory has changed since the last filemap.

Process:
1. Saves MD5 of current filemap (if exists)
2. Generates new filemap
3. MD5s new filemap
4. Compares checksums
5. Returns true if different, false if same

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut
