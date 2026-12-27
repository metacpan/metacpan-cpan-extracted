use strict;
use warnings;
use Test::More;

use Cwd qw(getcwd);
use File::Spec;
use File::Temp qw(tempdir);
use RocksDB::XS;

# Every code block in the SYNOPSIS and RECIPES sections of the main documentation must run as written
my $pod = do {
  my $file = $INC{'RocksDB/XS.pm'};
  open my $fh, '<', $file or die "$file: $!";
  local $/;
  <$fh>;
};

my (%examples, @order, $head1, $head2);
for my $line (split /\n/, $pod) {
  if ($line =~ /^=head1\s+(.+)/) { ($head1, $head2) = ($1, undef); next }
  elsif ($line =~ /^=head2\s+(.+)/) { $head2 = $1; next }
  next unless defined $head1 && ($head1 eq 'SYNOPSIS' || ($head1 eq 'RECIPES' && defined $head2));
  my $name = $head1 eq 'SYNOPSIS' ? 'SYNOPSIS' : $head2;
  push @order, $name unless exists $examples{$name};
  $examples{$name} .= $line =~ /^\s/ ? "$line\n" : "\n";
}

ok @order >= 10, 'found the examples';
my $cwd = getcwd;
for my $name (@order) {
  my $dir = tempdir(CLEANUP => 1);
  chdir $dir or die "$dir: $!";
  my ($output, @warnings) = ('');
  my $ok = do {
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    open my $handle, '>', \$output or die $!;
    my $old = select $handle;
    my $ok  = eval "package Example; use strict; use warnings; $examples{$name}; 1";
    select $old;
    $ok;
  };
  chdir $cwd or die "$cwd: $!";
  ok $ok, "example '$name' runs" or diag $@;
  if ($name eq 'Handling errors') {
    like "@warnings", qr/^RocksDB failed \(IOError\): IO error: /, 'error example warns about the lock';
  }
  else {
    is_deeply \@warnings, [], "example '$name' has no warnings";
  }
}

done_testing;
