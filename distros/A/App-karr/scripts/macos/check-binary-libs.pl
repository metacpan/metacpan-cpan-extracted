#!/usr/bin/env perl
# The macOS half of check-binary-libs.sh: fail if anything in a packed karr
# binary loads a library from outside the system.
#
# Usage: perl scripts/macos/check-binary-libs.pl <karr-binary>
#
# Checked are the loader and every Mach-O file in the PAR archive. A dependency
# is fine under /usr/lib or /System/Library, or as an @rpath/@loader_path/
# @executable_path reference to a file the archive carries. An absolute rpath
# outside the system fails too: it would pick up Homebrew or the build tree on a
# machine that has them. A dylib's own install name is not a dependency.
#
# Archive::Zip reads the archive with a chunk the size of the file, as PAR does:
# the signature behind it is too long for unzip to find the end of the zip.
use strict;
use warnings;
use Archive::Zip qw( :ERROR_CODES );
use File::Temp qw( tempdir );

my $bin = shift or die "usage: $0 <karr-binary>\n";
Archive::Zip::setChunkSize( -s $bin );
my $zip = Archive::Zip->new;
$zip->read($bin) == AZ_OK or die "FAIL: cannot read the PAR archive in $bin\n";

my $work = tempdir( CLEANUP => 1 );
my @objects = ( [ $bin, '(loader)' ] );
my %carried;
my $n = 0;
for my $member ( $zip->members ) {
  my $name = $member->fileName;
  next if $member->isDirectory || $name !~ /\.(?:bundle|dylib|so)\z/;
  my ($base) = $name =~ m{([^/]+)\z};
  my $to = "$work/" . $n++ . "-$base";
  $member->extractToFileNamed($to) == AZ_OK or die "FAIL: cannot extract $name\n";
  $carried{$base} = 1;
  push @objects, [ $to, $name ];
}
die "FAIL: no shared objects inside $bin -- is it a pp binary?\n" if @objects < 2;

sub otool {
  my ( $flag, $path ) = @_;
  open my $fh, '-|', 'otool', $flag, $path or die "cannot run otool: $!\n";
  my @lines = <$fh>;
  close $fh or die "otool $flag $path failed\n";
  return @lines;
}

my $system = qr{\A(?:/usr/lib/|/System/Library/)};
my ( @bad, %seen );
for my $obj (@objects) {
  my ( $path, $name ) = @$obj;
  my ( undef, $id ) = otool( '-D', $path );
  chomp $id if defined $id;

  my ( undef, @deps ) = otool( '-L', $path );
  for (@deps) {
    my ($dep) = /\A\s+(.+?) \(compatibility/ or next;
    next if defined $id && $dep eq $id;
    $seen{$dep} = 1;
    next if $dep =~ $system;
    if ( $dep =~ m{\A\@(?:rpath|loader_path|executable_path)/(?:.*/)?([^/]+)\z} ) {
      next if $carried{$1};
      push @bad, "$name needs $dep, which the binary does not carry";
      next;
    }
    push @bad, "$name needs $dep";
  }

  my $rpath;
  for ( otool( '-l', $path ) ) {
    $rpath = 1 if /\bcmd LC_RPATH\b/;
    next unless $rpath && /\A\s+path (.+?) \(offset/;
    my $dir = $1;
    $rpath = 0;
    push @bad, "$name has the rpath $dir" unless $dir =~ /\A\@/ || "$dir/" =~ $system;
  }
}

print 'Libraries the binary loads (' . @objects . " objects checked):\n";
print "  $_\n" for sort keys %seen;
if (@bad) {
  print STDERR "::error::$_\n" for @bad;
  print STDERR "FAIL: the binary needs files a Mac without Homebrew does not have.\n";
  exit 1;
}
print "runtime-libs check: only system libraries and the binary's own\n";
