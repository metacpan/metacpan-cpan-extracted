#!/usr/bin/env perl
# The DLLs a packed karr.exe needs on Windows, read from the PE import tables
# with Strawberry's objdump. Run with Strawberry Perl.
#
# Usage: perl scripts/windows/dll-deps.pl --bundle <archive>
#        perl scripts/windows/dll-deps.pl --check  <karr.exe>
#
# --bundle (build-binary.sh, between its two pp passes): walk the imports of
#   every DLL in the pp archive, transitively, and print each one found in
#   Strawberry's c\bin, one path a line, for pp -l. A hit in perl\bin is walked
#   but not printed: pp's loader carries perl5xx.dll and the toolchain runtime
#   beside it on its own, and a second copy via -l would only shadow it.
#
# --check (after the build; the Windows counterpart of check-binary-libs.sh):
#   run the exe once in a fresh PAR cache, where its loader drops the DLLs it
#   carries outside the zip (perl5xx.dll, the toolchain runtime, the -l ones),
#   then fail if any DLL in the archive or that cache imports one that is
#   neither among them nor part of Windows (System32, or an api-ms-win-* /
#   ext-ms-* API set). Checked by name, so the result does not depend on the
#   PATH it runs with -- a run of the exe would: Strawberry's c\bin or MSYS2's
#   /ucrt64/bin on PATH hide a missing DLL. The --version run is only there to
#   make the loader unpack; its exit status is reported, not judged.
use strict;
use warnings;
use Archive::Zip qw( :ERROR_CODES );
use Config;
use File::Temp qw( tempdir );
use Path::Tiny;
use Win32;

my ( $mode, $file ) = @ARGV;
die "usage: $0 --bundle <archive> | --check <karr.exe>\n"
  unless $file && $mode && $mode =~ /\A--(?:bundle|check)\z/;

# Config holds 8.3 short names (C:\STRAWB~1\perl\bin); the long ones read better
# in pp -l arguments and in the report.
my $perl_bin = path( Win32::GetLongPathName( $Config{bin} ) );
my $c_bin    = path( Win32::GetLongPathName( path( $Config{prefix} )->parent->child( 'c', 'bin' )->stringify ) );
my $objdump  = -f $c_bin->child('objdump.exe') ? $c_bin->child('objdump.exe')->stringify : 'objdump';
my $system32 = path( $ENV{SystemRoot} || 'C:/Windows', 'System32' );

sub imports {
  my ( $dll ) = @_;
  my @out = qx{"$objdump" -p "$dll"};
  die "objdump -p $dll failed\n" if $?;
  return map { /DLL Name: (\S+)/ ? $1 : () } @out;
}

sub is_system {
  my ( $name ) = @_;
  return $name =~ /\A(?:api|ext)-ms-/i || -f $system32->child($name);
}

# Every DLL member of a pp archive (a .par, or the zip behind a pp exe's
# loader), extracted under $dir.
sub archive_dlls {
  my ( $archive, $dir ) = @_;
  my $zip = Archive::Zip->new;
  $zip->read("$archive") == AZ_OK or die "cannot read the PAR archive in $archive\n";
  my ( @dlls, %seen );
  for my $member ( $zip->members ) {
    my $name = $member->fileName;
    # pp adds the libgit2 share tree twice (the -a and the Alien's own files);
    # the second extraction would fail on the read-only first copy.
    next if $member->isDirectory || $name !~ /\.dll\z/i || $seen{ lc $name }++;
    my $to = path( $dir, $name );
    $to->parent->mkpath;
    $member->extractToFileNamed("$to") == AZ_OK or die "cannot extract $name\n";
    $to->chmod(0644);    # the archive's read-only bit would keep CLEANUP from removing it
    push @dlls, $to;
  }
  die "no DLLs inside $archive -- is it a pp archive?\n" unless @dlls;
  return @dlls;
}

my $work = tempdir( CLEANUP => 1 );

if ( $mode eq '--bundle' ) {
  my @queue    = archive_dlls( $file, "$work/par" );
  my %provided = map { lc $_->basename => 1 } @queue;
  my ( %seen, @bundle );
  while ( my $dll = shift @queue ) {
    for my $name ( imports($dll) ) {
      next if $seen{ lc $name }++ || $provided{ lc $name };
      # Strawberry's own copies first: a same-named DLL in System32 is no
      # promise that a target has it.
      if ( -f $perl_bin->child($name) ) {
        push @queue, $perl_bin->child($name);
      }
      elsif ( -f $c_bin->child($name) ) {
        push @queue, $c_bin->child($name);
        push @bundle, $c_bin->child($name);
      }
      elsif ( !is_system($name) ) {
        warn 'dll-deps: '.$name.' (imported by '.path($dll)->basename.') is in neither '
          .'the archive, '.$perl_bin.', '.$c_bin.' nor '.$system32."\n";
      }
    }
  }
  print "$_\n" for map { $_->stringify } @bundle;
  exit 0;
}

my $exe = path($file)->absolute;
die "FAIL: no such file: $exe\n" unless -f $exe;

my $cache = path( $work, 'cache' );
$cache->mkpath;
{
  local $ENV{PAR_GLOBAL_TEMP} = $cache->canonpath;
  system( $exe->canonpath, '--version' );
  print "($exe --version in a fresh PAR cache: exit ".( $? >> 8 ).")\n";
}

my @archive = archive_dlls( $exe, "$work/par" );
my @loader  = grep { -f $_ && /\.dll\z/i } $cache->children;
my @objects = ( $exe, @archive, @loader );
my %provided = map { lc $_->basename => 1 } @objects;

my ( %system, %missing );
for my $obj (@objects) {
  for my $name ( imports($obj) ) {
    next if $provided{ lc $name };
    if   ( is_system($name) ) { $system{ lc $name } = 1 }
    else                      { push @{ $missing{$name} }, $obj->basename }
  }
}

# The cache holds the XS DLLs again under hashed names; the named ones are what
# the loader carries beside the archive.
my @carried = sort grep { !/\A[0-9a-f]{8}\.dll\z/i } map { $_->basename } @loader;
print scalar(@objects).' objects checked'."\n";
print "Carried by the loader, outside the archive: @carried\n";
print 'Windows DLLs imported: '.join( ' ', sort keys %system )."\n";
if (%missing) {
  printf "FAIL: %s, imported by: %s\n", $_, join( ' ', sort @{ $missing{$_} } )
    for sort keys %missing;
  print "FAIL: the exe needs DLLs that neither it nor Windows brings.\n";
  print "build-binary.sh bundles them with -l from Strawberry's c\\bin; check its\n";
  print "'Bundling:' line, and that dll-deps.pl --bundle found them there.\n";
  exit 1;
}
print "dll check: every import is in the exe or part of Windows\n";
