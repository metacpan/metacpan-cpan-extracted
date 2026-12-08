package Test::Utils;

use strict;
use Exporter;
use Test::More;
use FileHandle::Unget;
use File::Path qw( remove_tree );
use File::Spec::Functions qw( :ALL );
use File::Temp;

use vars qw( @EXPORT @ISA );
use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::MetaInfo;

@ISA = qw( Exporter );
@EXPORT = qw( CheckDiffs InitializeCache Module_Installed
  Broken_Pipe No_such_file_or_directory $TEMPDIR
  read_binary write_binary read_text write_text
);

use vars qw( $TEMPDIR );

$TEMPDIR = File::Temp::tempdir();

# ---------------------------------------------------------------------------

sub CheckDiffs
{
  my @pairs = @_;

  local $Test::Builder::Level = 2;

  foreach my $pair (@pairs)
  {
    my $filename = $pair->[0];
    my $output_filename = $pair->[1];

    print "Comparing $output_filename to $filename\n";

    my $difference = _first_difference($output_filename, $filename);

    if (defined $difference)
    {
      write_text("$output_filename.diff", "diff \"$output_filename\" \"$filename\"\n$difference");

      print "Failed: $difference";
      print "  See $output_filename.diff.\n";
      ok(0,"Computing differences between $filename and $output_filename");
      return;
    }
    else
    {
      print "Output $output_filename looks good.\n";
    }
  }

  ok(1,"Computing differences");
}

# ---------------------------------------------------------------------------

sub InitializeCache
{
  my $filename = shift;

  my $cache_file = catfile($TEMPDIR,'cache');

  remove_tree($cache_file) if -e $cache_file;

  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_file});

  my $filehandle = new FileHandle::Unget($filename);

  my $folder_reader =
      new Mail::Mbox::MessageParser( {
        'file_name' => $filename,
        'file_handle' => $filehandle,
        'enable_cache' => 1,
        'enable_grep' => 0,
      } );

  die $folder_reader unless ref $folder_reader;

  my $prologue = $folder_reader->prologue;

  # This is the main loop. It's executed once for each email
  while(!$folder_reader->end_of_file())
  {
    $folder_reader->read_next_email();
  }

  $filehandle->close();

  Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE();

  die "Couldn't initialize cache: Storable version not defined"
    unless defined $Storable::VERSION;

  # Check that the cache is actually there
  die "Couldn't initialize cache: Not modified so nothing written"
    unless -e Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($filename);
}

# ---------------------------------------------------------------------------

sub Module_Installed
{
  my $module_name = shift;

  $module_name =~ s#::#/#g;
  $module_name .= '.pm';

  foreach my $inc (@INC)
  {
    return 1 if -e catfile($inc,$module_name);
  }

  return 0;
}

# ---------------------------------------------------------------------------

sub No_such_file_or_directory
{
  my $filename = 0;

  $filename++ while -e $filename;

  local $!;

  my $foo = new FileHandle;
  $foo->open($filename);

  die q{Couldn't determine local text for "No such file or directory"}
    if $! eq '';

  return $!;
}

# ---------------------------------------------------------------------------

# I think this works, but I haven't been able to test it because I can't find
# a system which will report a broken pipe. Also, is there a pure Perl way of
# doing this?
sub Broken_Pipe
{
  my $script_path = catfile($TEMPDIR,'broken_pipe.pl');
  my $dev_null = devnull();

  write_text($script_path, <<EOF);
unless (open B, '-|')
{
  open(F, "|$^X -pe 'print' 2>$dev_null");
  print F 'x';
  close F;
  exit;
}
EOF

  my $result = `$^X $script_path 2>&1 1>$dev_null`;

  $result = '' unless defined $result;

  return $result;
}

# ---------------------------------------------------------------------------

# Returns a description of the first line that differs between two files, or
# undef if they are the same
sub _first_difference
{
  my ($actual_filename, $expected_filename) = @_;

  my @actual = split /^/, read_binary($actual_filename);
  my @expected = split /^/, read_binary($expected_filename);

  my $max = @actual > @expected ? scalar @actual : scalar @expected;

  for (my $i = 0; $i < $max; $i++)
  {
    my $actual_line = defined $actual[$i] ? $actual[$i] : "<end of file>\n";
    my $expected_line = defined $expected[$i] ? $expected[$i] : "<end of file>\n";

    next if $actual_line eq $expected_line;

    return "line " . ($i + 1) . " differs\n< $actual_line> $expected_line";
  }

  return undef;
}

# ---------------------------------------------------------------------------

sub read_binary
{
  my $filename = shift;

  open my $fh, '<', $filename or die "Can't open $filename: $!";
  binmode $fh;
  local $/;
  my $data = <$fh>;
  close $fh;

  return defined $data ? $data : '';
}

# ---------------------------------------------------------------------------

sub write_binary
{
  my ($filename, $data) = @_;

  open my $fh, '>', $filename or die "Can't write $filename: $!";
  binmode $fh;
  print $fh $data;
  close $fh or die "Can't write $filename: $!";
}

# ---------------------------------------------------------------------------

# Read a whole file. If $normalize_crlf is true, Windows line endings become
# "\n".
sub read_text
{
  my ($filename, $normalize_crlf) = @_;

  my $text = read_binary($filename);
  $text =~ s/\r\n/\n/g if $normalize_crlf;

  return $text;
}

# ---------------------------------------------------------------------------

sub write_text
{
  my ($filename, $text) = @_;

  write_binary($filename, $text);
}

# ---------------------------------------------------------------------------

1;
