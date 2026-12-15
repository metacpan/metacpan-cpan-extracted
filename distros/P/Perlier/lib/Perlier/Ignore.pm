package Perlier::Ignore;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

use Cwd ();
use File::Basename qw(dirname);
use File::Spec;
use Perlier::Glob qw(glob_regex);

# The patterns of ignore files in .gitignore's syntax, each relative to the
# directory of its file. Of the optional files, those missing are skipped.
sub new($class, %files) {
  my @files = (
    (grep { -f } @{$files{optional} // []}),
    @{$files{required} // []},
  );
  my @rules;
  for my $file (@files) {
    open my $fh, '<:encoding(UTF-8)', $file or die "$file: $!\n";
    my $base = Cwd::abs_path(dirname($file));
    while (my $line = <$fh>) {
      chomp $line;
      $line =~ s/\r\z//;
      $line =~ s/(?<!\\)\s+\z//;
      next if $line eq '' || $line =~ /\A#/;
      my $negate = $line =~ s/\A!//;
      $line =~ s/\A\\(?=[#!])//;
      my $dir_only = $line =~ s{/\z}{};
      # With a slash before its end, a pattern is anchored to its file's
      # directory; without one, it matches a name at any depth
      my $anchored = $line =~ m{/};
      $line =~ s{\A/}{};
      my $re =
        eval { glob_regex($anchored ? $line : "**/$line") } //
        die "$file:$.: $@";
      push @rules, {
        base => $base,
        re => $re,
        negate => $negate,
        dir_only => $dir_only,
      };
    }
  }
  return bless { rules => \@rules }, $class;
}

sub ignores($self, $path) {
  my $abs = File::Spec->rel2abs($path);
  $abs = Cwd::abs_path($abs) // $abs;
  # As git: what is inside an ignored directory stays ignored
  my @parts = split m{/}, $abs;
  for my $n (2 .. $#parts) {
    my $dir = join '/', @parts[0 .. $n - 1];
    return !!1 if $self->_matches($dir, !!1);
  }
  return $self->_matches($abs, -d $abs);
}

# The last matching pattern decides
sub _matches($self, $abs, $is_dir) {
  my $ignored = !!0;
  for my $rule ($self->{rules}->@*) {
    next if $rule->{dir_only} && !$is_dir;
    my $rel = _relative($abs, $rule->{base}) // next;
    $ignored = !$rule->{negate} if $rel =~ $rule->{re};
  }
  return $ignored;
}

sub _relative($abs, $base) {
  return if index($abs, "$base/") != 0;
  return substr $abs, length($base) + 1;
}

1;

__END__

=head1 NAME

Perlier::Ignore - which files perlier leaves alone

=head1 SYNOPSIS

  my $ignore = Perlier::Ignore->new(optional => [
    '.gitignore',
    '.perlierignore',
  ]);
  say 'skipped' if $ignore->ignores('t/fixtures/lines.pl');

=head1 DESCRIPTION

Reads ignore files in F<.gitignore>'s syntax: C<#> comments, C<!> to
include again, a trailing C</> for directories only, a leading or inner
C</> to anchor a pattern to the directory of its file, C<*>, C<?>, C<**>
and C<[...]>. Of the patterns that match, the last one decides; a file in
an ignored directory stays ignored.

=cut
