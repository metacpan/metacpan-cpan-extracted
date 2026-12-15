use strict;
use warnings;
use FileHandle::Unget;
use File::Spec::Functions qw(:ALL);
use Test::More tests => 14;
use File::Temp;
use lib 't';
use Test::Utils qw( read_text );

my $tmp = File::Temp->new();
close $tmp;

# Test "print" and "syswrite" to write/append a file, close $fh
{
  my $fh1 = FileHandle->new(">" . $tmp->filename);
  my $fh = FileHandle::Unget->new($fh1);
  print $fh "first line\n";
  close $fh;

  $fh1 = FileHandle->new(">>" . $tmp->filename);
  $fh = FileHandle::Unget->new($fh1);
  syswrite $fh, "second line\n";
  FileHandle::Unget::close($fh);

  my $results = read_text($tmp->filename);

  # 1
  is($results, "first line\nsecond line\n", 'syswrite()');
}

# Test input_line_number and scalar line reading, $fh->close
{
  my $fh1 = FileHandle->new($tmp->filename);
  my $fh = FileHandle::Unget->new($fh1);

  # 2
  is($fh->input_line_number(),0,'input_line_number()');

  my $line = <$fh>;
  # 3
  is($line,"first line\n",'First line');

  $line = <$fh>;
  # 4
  is($fh->input_line_number(),2,'Second line');

  $fh->close;
}

# Test array line reading, eof $fh
{
  my $fh1 = FileHandle->new($tmp->filename);
  my $fh = FileHandle::Unget->new($fh1);

  my @lines = <$fh>;
  # 5
  is($#lines,1,'getlines()');
  # 6
  is($lines[0],"first line\n",'First line');
  # 7
  is($lines[1],"second line\n",'Second line');

  # 8
  ok(eof $fh,'EOF');

  $fh->close;
}

# Test byte reading
{
  my $fh1 = FileHandle->new($tmp->filename);
  my $fh = FileHandle::Unget->new($fh1);

  my $buf;
  my $result = read($fh, $buf, 8);

  # 9
  is($buf,'first li','read() function (filehandle)');
  # 10
  is($result,8,'Number of bytes read (filehandle)');

  $fh->close;
}

# Test byte ->reading
{
  my $fh1 = FileHandle->new($tmp->filename);
  my $fh = FileHandle::Unget->new($fh1);

  my $buf;
  my $result = $fh->read($buf, 8);

  # 11
  is($buf,'first li','read() method (filehandle)');
  # 12
  is($result,8,'Number of bytes read (filehandle)');

  $fh->close;
}

# Inherited class methods must keep working after the first call, and new_tmpfile must support unget
{
  FileHandle::Unget->new_tmpfile;
  my $fh = FileHandle::Unget->new_tmpfile;
  $fh->ungets('x');

  # 13
  is(getc($fh), 'x', 'Unget on a second new_tmpfile handle');
}

# A bareword filehandle passed as a glob
{
  open FH, '<', $tmp->filename or die "Can't open $tmp: $!";
  my $fh = FileHandle::Unget->new(*FH);
  $fh->ungets("x\n");

  # 14
  is(scalar <FH>, "x\n", 'new(*FH)');

  close FH;
}
