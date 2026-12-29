use strict;
use warnings;

# Every example in the documentation is run, and has to generate exactly what the comment above it says:
#
#   # "SELECT * FROM users WHERE id = ?", 23
#   $sql->select('users', '*', {id => 23});
#
# The comment is a Perl list, and it can continue on lines that start with "#" and three spaces, which are joined
# with one space. Each section is a scope of its own that starts with "my $sql = SQL::Abstract::XS->new".
#
# To write a new example use "# ?" for the comment and run this test with TEST_FILL_EXAMPLES=1, which replaces the
# question mark with what is generated. Then read it.
use Test::More;
use File::Basename qw(dirname);
use SQL::Abstract::XS;

my (@examples, %fill);

# Perl code for a result, the way the comments are written
sub write_value {
  my ($value, $statement) = @_;
  return 'undef' unless defined $value;
  return '[' . join(', ', map { write_value($_) } @$value) . ']' if ref $value eq 'ARRAY';
  return '{' . join(', ', map { "$_ => " . write_value($value->{$_}) } sort keys %$value) . '}' if ref $value eq 'HASH';
  return $value       if $value               =~ /^-?(?:0|[1-9]\d{0,8})(?:\.\d+)?$/;
  return qq{"$value"} if $statement && $value !~ /["\\\$\@]/;
  return "'" . ($value =~ s/([\\'])/\\$1/gr) . "'";
}

sub write_result {
  my ($indent, @result) = @_;
  my @lines = ("$indent# ");
  for my $i (0 .. $#result) {
    my $part = write_value($result[$i], !$i) . ($i < $#result ? ', ' : '');

    # Long statements continue on the next line, at a place where the space cannot be mistaken
    while (length($lines[-1]) + length($part) > 118) {
      my $room  = 118 - length $lines[-1];
      my $break = $room > 0 && substr($part, 0, $room) =~ /^(.*[^ ]) [^ ]/s ? length $1 : undef;
      if    (defined $break)            { $lines[-1] .= substr $part, 0, $break, ''; $part =~ s/^ // }
      elsif ($lines[-1] =~ /^\s*#\s*$/) {last}
      $lines[-1] =~ s/\s+$//;
      push @lines, "$indent#   ";
    }
    $lines[-1] .= $part;
  }
  s/\s+$// for @lines;
  return @lines;
}

sub check {
  my ($id, $got, $expected) = @_;
  my $example = $examples[$id];
  if ($expected) { is_deeply $got, $expected, "$example->{file} line $example->{line}" }
  else           { $fill{$example->{path}}{$example->{line}} = [write_result($example->{indent}, @$got)] }
}

for my $file ('SQL/Abstract/XS.pm', 'SQL/Abstract/XS/Tutorial.pod') {
  my $path  = dirname($INC{'SQL/Abstract/XS.pm'}) . '/' . ($file =~ s!^SQL/Abstract/!!r);
  my @lines = do { open my $handle, '<', $path or die "$path: $!"; <$handle> };
  chomp @lines;

  # Indented lines after the first "=head1" are code, except for what needs a database, tables and the method signatures
  my ($code, $pod, @block) = ('', 0);
  my $count = @examples;
  my $flush = sub {
    my $block = join "\n", map { $_->[1] } @block;
    if ($block !~ /Mojo::|SQL::Abstract::Pg|\$dbh\b|\$table\b|\\%values|where\(\$where/) {
      while (my $line = shift @block) {
        my ($number, $text) = @$line;
        if ($text =~ /^(\s+)# (\?|["'].*)$/) {
          my ($indent, $expected) = ($1, $2);
          $expected .= ' ' . $1 while @block && $block[0][1] =~ /^\s+#   (\S.*)$/ && shift @block;
          my $statement = '';
          while (my $next = shift @block) {
            $statement .= "$next->[1]\n";
            last if $next->[1] =~ /;\s*$/;
          }
          $statement =~ s/;\s*$// or die "$path line $number: no statement for the comment\n";
          push @examples, {file => $file, path => $path, line => $number, indent => $indent};
          $expected = $expected eq '?' ? 'undef' : "[$expected]";
          $code .= "main::check($#examples, [$statement], $expected);\n";
        }
        else { $code .= "$text\n" }
      }
    }
    @block = ();
  };
  for my $i (0 .. $#lines) {
    if ($lines[$i] =~ /^=head[12]\s/) {
      $flush->();
      $code .= "}\n}\n" if $pod++;
      $code .= "{\nmy \$sql = SQL::Abstract::XS->new;\n{;\n";
    }
    elsif ($lines[$i] =~ /^=cut/)          { $pod = 0 if !$pod }
    elsif ($pod && $lines[$i] =~ /^\s+\S/) { push @block, [$i + 1, $lines[$i]] }
    elsif ($lines[$i] =~ /\S/)             { $flush->() }
  }
  $flush->();
  $code .= "}\n}\n" if $pod;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  ok eval "package SQLAXSExamples; use strict; use warnings; $code; 1", "examples in $file run" or diag $@;
  is_deeply \@warnings, [], "examples in $file do not warn";
  ok @examples - $count >= 10, "found the examples in $file (" . (@examples - $count) . ')';

  next unless my $fill = $fill{$path};
  if ($ENV{TEST_FILL_EXAMPLES}) {
    open my $handle, '>', $path or die "$path: $!";
    print $handle map {"$_\n"} map { $fill->{$_ + 1} ? @{$fill->{$_ + 1}} : $lines[$_] } 0 .. $#lines;
    close $handle or die "$path: $!";
    diag "filled in " . keys(%$fill) . " examples in $path";
  }
  else {
    fail "$file line $_ has no result yet" for sort { $a <=> $b } keys %$fill;
  }
}

done_testing;
