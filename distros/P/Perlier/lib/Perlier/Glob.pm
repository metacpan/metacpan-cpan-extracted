package Perlier::Glob;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

use Exporter qw(import);
our @EXPORT_OK = qw(glob_regex);

my %GLOB = ('**/' => '(?:.*/)?', '**' => '.*', '*' => '[^/]*', '?' => '[^/]');

# *, **, ?, [...], {a,b} and \ escapes, as minimatch reads them
sub glob_regex ($glob) {
  my $re = '';
  my $braces = 0;
  my @tokens =
    $glob =~ m{\\.|\*\*/|\*\*|\*|\?|\[!?\]?[^\]]*\]|[{},]|[^\\*?\[{},]+|.}gs;
  for my $tok (@tokens) {
    if (exists $GLOB{$tok}) {
      $re .= $GLOB{$tok};
    } elsif ($tok eq '{') {
      $braces++;
      $re .= '(?:';
    } elsif ($tok eq '}' && $braces) {
      $braces--;
      $re .= ')';
    } elsif ($tok eq ',' && $braces) {
      $re .= '|';
    } elsif ($tok =~ /\A\[(!?)(.+)\]\z/s) {
      my ($not, $set) = ($1, quotemeta $2);
      $re .= '[' . ($not ? '^' : '') . ($set =~ s/\\-/-/gr) . ']';
    } elsif ($tok =~ /\A\\(.)\z/s) {
      $re .= quotemeta $1;
    } else {
      $re .= quotemeta $tok;
    }
  }
  die "unbalanced braces in '$glob'\n" if $braces;
  return qr/\A$re\z/;
}

1;

__END__

=head1 NAME

Perlier::Glob - glob patterns as regular expressions

=head1 SYNOPSIS

  use Perlier::Glob qw(glob_regex);
  'lib/A.pm' =~ glob_regex('lib/**/*.pm');   # true

=head1 FUNCTIONS

=head2 glob_regex($glob)

A regex matching a whole path: C<*> and C<?> stay within one directory,
C<**> crosses them, C<[...]>, C<{a,b}> and C<\> escapes as in minimatch.
Dies on unbalanced braces.

=cut
