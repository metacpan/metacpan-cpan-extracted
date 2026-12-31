package XML::LibXML::MoreFunctions::Regexp;

# Regular expressions of XPath (XML Schema syntax, with some extensions), translated to Perl

use 5.030000;
use strict;
use warnings;

# Character properties used in the translated expressions

my $PKG = __PACKAGE__;

sub IsNameStart
{
  return << 'EOF_';
3A
41	5A
5F
61	7A
C0	D6
D8	F6
F8	2FF
370	37D
37F	1FFF
200C	200D
2070	218F
2C00	2FEF
3001	D7FF
F900	FDCF
FDF0	FFFD
10000	EFFFF
EOF_
}

sub IsNameChar
{
  return &IsNameStart () . << 'EOF_';
2D	2E
30	39
B7
300	36F
203F	2040
EOF_
}

sub IsWordChar
{
  return "!utf8::P\n-utf8::Z\n-utf8::C\n";
}

sub IsBlank
{
  return "9	A\nD\n20\n";
}

my %property =
(
  's' => "p{${PKG}::IsBlank}",
  'i' => "p{${PKG}::IsNameStart}",
  'c' => "p{${PKG}::IsNameChar}",
  'w' => "p{${PKG}::IsWordChar}",
  'd' => 'p{Gc=Nd}',
);

my %control = ('n' => "\n", 'r' => "\r", 't' => "\t");

sub hexChar
{
  return sprintf ('\x{%X}', ord ($_[0]));
}

# Parse an escape sequence at the current position (after the backslash); returns
# a single character, or an expression for a set of characters 

sub parseEscape
{
  my $re = shift;

  return ($control{$1} // $1, undef) if ($$re =~ m/\G([nrt\\|.?*+(){}\-\[\]^\$])/gc);

  if ($$re =~ m/\G([sicwd])/gci)
    {
      my $c = $1;
      my $p = $property{lc ($c)};
      $p =~ s/^p/P/ if ($c ne lc ($c));
      return (undef, "\\$p");
    }

  return (undef, "\\$1\{Gc=$2}")  if ($$re =~ m/\G([pP])\{([LMNPZSC][a-z]?)\}/gc);
  return (undef, "\\$1\{Blk=$2}") if ($$re =~ m/\G([pP])\{Is([a-zA-Z0-9\-]+)\}/gc);

  die ("invalid escape sequence \\" . substr ($$re, pos ($$re) // 0, 1) . "\n");
}

# Parse a character class at the current position (after the opening bracket)

sub parseClass
{
  my ($re, $i) = @_;

  my ($chars, $sets, $except) = ('', '');

  my $not = $$re =~ m/\G\^/gc;

  my $single = sub
  {
    return &parseEscape ($re) if ($$re =~ m/\G\\/gc);
    return ($1, undef) if ($$re =~ m/\G([^\[\]])/gcs);
    die ("unescaped [ in character class\n") if ($$re =~ m/\G\[/gc);
    die ("unterminated character class\n");
  };

  while (1)
    {
      if ("$chars$sets" ne '')
        {
          last if ($$re =~ m/\G\]/gc);

          if ($$re =~ m/\G-\[/gc)
            {
              $except = &parseClass ($re, $i);
              $$re =~ m/\G\]/gc or die ("] expected after character class subtraction\n");
              last;
            }
        }
      elsif ($$re =~ m/\G\]/gc)
        {
          die ("empty character class\n");
        }

      my ($c, $set) = $single->();

      if (defined ($set))
        {
          $sets .= $set;
        }
      elsif ($$re =~ m/\G-(?=[^\[\]])/gc)
        {
          my ($d) = $single->();
          die ("invalid range in character class\n") unless (defined ($d) && (ord ($c) <= ord ($d)));
          $chars .= &hexChar ($c) . '-' . &hexChar ($d);
        }
      else
        {
          $chars .= &hexChar ($c);
        }
    }

  my $class;

  if ($i && ($sets ne ''))
    {
      # Properties such as \p{Lu} are not affected by the flag i
      $class = "(?-i:[$sets])";
      $class = "(?:[$chars]|$class)" if ($chars ne '');
      $class = "(?:(?!$class)(?s:.))" if ($not);
    }
  else
    {
      $class = '[' . ($not ? '^' : '') . "$chars$sets]";
    }

  $class = "(?:(?!$except)$class)" if (defined ($except));

  return $class;
}

# Flag x: remove white space, except in character classes

sub removeSpaces
{
  my $re = shift;

  my ($out, $depth) = ('', 0);

  while ($re =~ m/\G(\\?)([ \t\r\n]*)(.?)/gcs)
    {
      my ($esc, $space, $c) = ($1, $2, $3);
      last if ("$esc$space$c" eq '');
      $out .= $esc . ($depth ? $space : '') . $c;
      next if ($esc && (! ($depth && $space)));
      $depth++ if ($c eq '[');
      $depth-- if (($c eq ']') && $depth);
    }

  return $out;
}

# Returns the Perl expression and the number of groups

sub translate
{
  my ($re, $flags) = @_;

  my ($i, $m, $s, $x, $q) = map { index ($flags, $_) >= 0 } qw (i m s x q);

  return (quotemeta ($re), 0) if ($q);

  $re = &removeSpaces ($re) if ($x);

  my ($out, $groups) = ('', 0);

  pos ($re) = 0;

  # False when there is nothing to repeat
  my $atom = 0;

  while (pos ($re) < length ($re))
    {
      my $after = $atom;
      $atom = 1;

      if ($re =~ m/\G\\([1-9][0-9]*)/gc)
        {
          # Use as many digits as there are groups
          my $n = $1;
          while ($n > $groups)
            {
              chop ($n);
              pos ($re)--;
              die ("reference to a group which does not exist\n") if ($n eq '');
            }
          # A group which was not used matches the empty string
          $out .= "(?($n)\\g{$n})";
        }
      elsif ($re =~ m/\G\\/gc)
        {
          my ($c, $set) = &parseEscape (\$re);
          $out .= defined ($c) ? &hexChar ($c) : $i ? "(?-i:$set)" : $set;
        }
      elsif ($re =~ m/\G\[/gc)
        {
          $out .= &parseClass (\$re, $i);
        }
      elsif ($re =~ m/\G\(\?/gc)
        {
          $re =~ m/\G:/gc or die ("invalid group (?\n");
          $out .= '(?:';
          $atom = 0;
        }
      elsif ($re =~ m/\G\(/gc)
        {
          $out .= '(';
          $groups++;
          $atom = 0;
        }
      elsif ($re =~ m/\G([)|])/gc)
        {
          $out .= $1;
          $atom = 0 if ($1 eq '|');
        }
      elsif ($re =~ m/\G\^/gc)
        {
          $out .= $m ? '(?m:^)' : '\A';
        }
      elsif ($re =~ m/\G\$/gc)
        {
          $out .= $m ? '(?m:$)' : '\z';
        }
      elsif ($re =~ m/\G\./gc)
        {
          $out .= $s ? '(?s:.)' : '[^\n\r]';
        }
      elsif ($re =~ m/\G((?:[*+?]|\{[0-9]+(?:,[0-9]*)?\})\??)/gc)
        {
          $out .= $1;
          die ("quantifier follows nothing\n") unless ($after);
          die ("quantifier after a quantifier\n") if ($re =~ m/\G[*+?{]/gc);
        }
      elsif ($re =~ m/\G([{}\]])/gc)
        {
          die ("unescaped $1\n");
        }
      else
        {
          $re =~ m/\G(.)/gcs;
          $out .= &hexChar ($1);
        }
    }

  return ($out, $groups);
}

# Compiled expressions

my %cache;

sub compile
{
  my ($pattern, $flags) = @_;

  $flags //= '';

  my $key = "$flags/$pattern";

  return $cache{$key} if ($cache{$key});

  die ("invalid flags \"$flags\"\n") if ($flags =~ m/[^smixq]/);

  my $res = eval
  {
    no warnings;
    my ($re, $groups) = &translate ($pattern, $flags);
    $re = index ($flags, 'i') >= 0 ? qr/$re/ui : qr/$re/u;
    { re => $re, groups => $groups, empty => scalar ('' =~ $re) }
  };

  unless ($res)
    {
      (my $err = $@) =~ s/(?: in regex)?; marked by <-- HERE.*//s;
      $err =~ s/ at \S+ line \d+\.?\s*$//;
      $err =~ s/\s+$//;
      die ("invalid regular expression \"$pattern\": $err\n");
    }

  %cache = () if (scalar (keys (%cache)) >= 1000);

  return $cache{$key} = $res;
}

sub matches
{
  my ($str, $pattern, $flags) = @_;
  my $re = &compile ($pattern, $flags)->{re};
  return $str =~ $re ? 1 : 0;
}

# Split a replacement string into strings and group numbers (references)

sub parseReplacement
{
  my ($str, $groups) = @_;

  my @part;

  pos ($str) = 0;

  while (pos ($str) < length ($str))
    {
      if ($str =~ m/\G([^\\\$]+)/gc)
        {
          push (@part, $1);
        }
      elsif ($str =~ m/\G\\([\\\$])/gc)
        {
          push (@part, $1);
        }
      elsif ($str =~ m/\G\$([0-9]+)/gc)
        {
          # Use as many digits as there are groups, but at least one
          my $n = $1;
          while ((length ($n) > 1) && ($n > $groups))
            {
              chop ($n);
              pos ($str)--;
            }
          $n += 0;
          push (@part, \$n) if ($n <= $groups);
        }
      else
        {
          die ("invalid replacement string \"$str\"\n");
        }
    }

  return @part;
}

sub replace
{
  my ($str, $pattern, $replacement, $flags) = @_;

  my $c = &compile ($pattern, $flags);

  die ("regular expression \"$pattern\" matches the empty string\n") if ($c->{empty});

  my @part = index ($flags // '', 'q') >= 0 
           ? ($replacement) 
           : &parseReplacement ($replacement, $c->{groups});

  $str =~ s/$c->{re}/
    my @group = ($&, @{^CAPTURE});
    join ('', map { ref ($_) ? $group[$$_] \/\/ '' : $_ } @part)
  /gex;

  return $str;
}

1;
