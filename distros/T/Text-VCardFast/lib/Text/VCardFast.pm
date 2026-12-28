package Text::VCardFast;

use strict;
use warnings;

use Carp qw(croak);
use Scalar::Util qw(looks_like_number);
use MIME::Base64 qw(encode_base64);
use overload ();

require Exporter;

our @ISA = qw(Exporter);

# Items to export into callers namespace by default. Note: do not export
# names by default without a very good reason. Use EXPORT_OK instead.
# Do not simply export all your public functions/methods/constants.

# This allows declaration	use Text::VCardFast ':all';
# If you do not need this, moving things directly into @EXPORT or @EXPORT_OK
# will save memory.
our %EXPORT_TAGS = ( 'all' => [ qw(
	vcard2hash
	hash2vcard
) ] );

our @EXPORT_OK = ( @{ $EXPORT_TAGS{'all'} } );

our @EXPORT = qw(
	vcard2hash
	hash2vcard
);

our $VERSION = '0.17';

require XSLoader;
XSLoader::load('Text::VCardFast', $VERSION);

# public API

sub vcard2hash { &vcard2hash_c }
sub hash2vcard { &hash2vcard_pp }

# Implementation

# Deepest BEGIN nesting vcard2hash allows (the C parser recurses once per
# BEGIN, so unbounded nesting would run it out of stack).  Real data nests
# three or four deep.  Override per call with max_depth.
our $MAX_DEPTH = 64;

# A max_depth asked for past this is clamped to it, as in the C parser:
# past it, deep enough input could overflow the C stack again.
our $HARD_MAX_DEPTH = 1000;

# The depth both parsers use for a max_depth option: 0, negative or not a
# number means $MAX_DEPTH (itself 64 if it is no better), a fraction is
# truncated, and past $HARD_MAX_DEPTH is clamped to it.  Worked out here,
# once, so the C parser never sees a value an int can't hold.
sub _max_depth {
  my ($Depth) = @_;
  for my $D ($Depth, $MAX_DEPTH, 64) {
    next unless defined $D and looks_like_number($D) and int($D) > 0;
    return int($D) > $HARD_MAX_DEPTH ? $HARD_MAX_DEPTH : int($D);
  }
}

sub vcard2hash_c {
    # the input by reference: it is only copied where something has to
    # change in it (which _vcard2hash does for CRs, in C)
    # (an object is read as its string form, which may be characters)
    my $vcard = ref $_[0] ? \"$_[0]" : \$_[0];
    my %params = @_[1 .. $#_];
    # (the usual case, no option and the default left alone, without
    # the call)
    $params{max_depth} = !defined $params{max_depth} && $MAX_DEPTH eq '64'
      ? 64 : _max_depth($params{max_depth});
    # (always set, as cr_is_eol is below: characters out for characters
    # in, as from vcard2hash_pp, never bytes flagged as UTF-8 on request)
    $params{is_utf8} = utf8::is_utf8($$vcard) ? 1 : 0;
    if ($params{is_utf8}) {
        my $copy = $$vcard;
        utf8::encode($copy);
        $vcard = \$copy;
    }
    # as _prepare does, but leaving the CRs to _vcard2hash
    if (index($$vcard, "\0") >= 0) {
        (my $copy = $$vcard) =~ tr/\0//d;
        $vcard = \$copy;
    }
    # (always set: it is not an option for the caller)
    $params{cr_is_eol} = $$vcard =~ m/\n\S/ ? 0 : 1;
    return Text::VCardFast::_vcard2hash($$vcard, \%params);
}

# pureperl version

# VCard parsing and formatting {{{

my %RFC6868Map = ("n" => "\n", "^" => "^", "'" => "\"");
my %RFC6868RevMap = reverse %RFC6868Map;

# The characters that end a property name or group, and a parameter name,
# when the line is read back.
my $NameEnds = qr/[\r\n:;.]/;
my $ParamEnds = qr/[\r\n=;:]/;

my $Pos = 1;
my @PropOutputOrder = qw(version fn n nickname lang gender org title role bday anniversary email tel adr url impp);
my %PropOutputOrder = map { $_ => $Pos++ } @PropOutputOrder;
my @ParamOutputOrder = qw(type pref);
my %ParamOutputOrder = map { $_ => $Pos++ } @ParamOutputOrder;

# The C parser reads a C string, so a NUL would silently end the input
# there: drop NULs instead (some feeds have them).  Both parsers read the
# input as this leaves it: vcard2hash_c does the same steps itself, with
# the CRs left to _vcard2hash, in C.
sub _prepare {
  my ($vcard) = @_;
  # (each tr only where it has something to drop: tr copies the input)
  $vcard =~ tr/\0//d if index($vcard, "\0") >= 0;
  # (/a: only ASCII whitespace counts, as in vcard2hash_c, which tests
  # the UTF-8 octets)
  unless ($vcard =~ m/\n\S/a) {
    # cruddy card with \r as line separator?
    $vcard =~ tr/\r/\n/;
  }
  # Then a CR means nothing: vparse.c skips it nearly everywhere, but not
  # between a newline and the space or tab that makes it a fold ("\n\r "
  # is not a fold to it), so take it out up front.
  $vcard =~ tr/\r//d if index($vcard, "\r") >= 0;
  return $vcard;
}

sub vcard2hash_pp {
  my $vcard = _prepare(shift);
  my %params = @_;
  return _pp_parse(\%params, $vcard);
}

# ASCII-only lowercasing, as vparse.c's LC
sub _lc { (my $s = shift) =~ tr/A-Z/a-z/; return $s }

# This reads the same grammar as vparse.c, step for step, and has to stay
# in line with it: t/Consistency.t compares the two.
sub vcardlines2hash_pp {
  my $args = shift;
  return _pp_parse($args, join "\n", @_);
}

sub _pp_parse {
  my ($args, $text) = @_;

  # CRs are dropped (vcard2hash_pp has already done so; this is for
  # direct callers of vcardlines2hash_pp), and a folded line (a newline
  # then a space or tab) is joined wherever one comes, as in vparse.c.
  # After that, each line holds one property, after any leading
  # whitespace.
  $text =~ tr/\r//d if index($text, "\r") >= 0;
  $text =~ s/\n[ \t]//g;

  my %MultiField = map { $_ => 1 } @{$args->{multival} || []};
  my %MultiParam = map { $_ => 1 } @{$args->{multiparam} || []};
  my $MaxDepth = _max_depth($args->{max_depth});

  my $Top = {};
  my @Path;
  my $Current = $Top;
  while ($text =~ /^[ \t]*+([^\n]+)/mg) {
    my $line = $1;

    # a plain BEGIN or END line (nothing to unescape, no group or
    # parameters) needs nothing more than its type
    my ($Prop, $Name);
    if ($line =~ /^(begin|end):([^\\;]*)$/i and not $MultiField{begin} || $MultiField{end}) {
      $Name = _lc($1);
      $Prop = { name => $Name, value => $2 };
    }
    else {
      $Prop = _pp_property($line, $args, \%MultiField, \%MultiParam);
      $Name = $Prop->{name};
    }

    if ($Name eq 'begin' or $Name eq 'end') {
      _pp_die('Params on BEGIN field', $line) if $Prop->{params} or $Prop->{values};
      _pp_die('Group on BEGIN or END field', $line) if exists $Prop->{group};
      if ($Name eq 'begin') {
        die "Components nested too deep (more than $MaxDepth)\n"
          if @Path >= $MaxDepth;
        my $Card = { type => _lc($Prop->{value}), properties => {} };
        push @{$Current->{objects}}, $Card;
        push @Path, $Current;
        $Current = $Card;
      }
      else {
        _pp_die('Closed a different card name than opened', $line)
          unless @Path and _lc($Prop->{value}) eq $Current->{type};
        $Current = pop @Path;
        return $Top if $args->{only_one} and not @Path;
      }
      next;
    }

    # a property outside any component has nowhere to go: dropped, as in C
    push @{$Current->{properties}{$Name}}, $Prop if @Path;
  }

  die "VCard not completed\n" if @Path;

  return $Top;
}

# quotes at most the first 120 characters of the line
sub _pp_die {
  my ($reason, $line) = @_;
  $line = substr($line, 0, 120) . '...' if length $line > 120;
  die "$reason: " . _escape($line) . "\n";
}

# text for an error message, with anything but printable ASCII as \x{..}
sub _escape { (my $s = shift) =~ s/([^\x20-\x7e])/sprintf '\x{%x}', ord $1/ge; return $s }

# one escaped character, after a backslash
sub _pp_unescape {
  my ($c, $line) = @_;
  _pp_die('EOF after backslash', $line) if $c eq '';
  return ($c eq 'n' or $c eq 'N') ? "\n" : $c;
}

# what follows a ^ (RFC 6868); pos() is just past the ^
sub _pp_caret {
  my ($lineref) = @_;
  return $RFC6868Map{$1} if $$lineref =~ /\G(['n^])/gc;
  return '^';    # and the next character is read as usual
}

sub _pp_property {
  my ($line, $args, $MultiField, $MultiParam) = @_;
  my %Prop;

  # 5.8.2 - '[group "."] name *(";" param) ":" value'
  $line =~ /\G([^;:]*)([;:])/gc
    or _pp_die('End of line while parsing entry name', $line);
  my ($Key, $Sep) = ($1, $2);
  if ($Key =~ /^([^.]*)\.(.*)$/s) {
    my ($Group, $Rest) = ($1, $2);
    _pp_die('Multiple group levels in property name', $line) if $Rest =~ /\./;
    $Prop{group} = _lc($Group);
    $Key = $Rest;
  }
  $Prop{name} = _lc($Key);

  my @Params;    # [name, value], in order
  if ($Sep eq ';') {
    PARAM: while (1) {
      # (the ; or : of a bare parameter is only looked at, for the loop
      # below to read: on a character string, setting pos back over it
      # would cost a walk along the whole line)
      $line =~ /\G([^=;:]*+)(=|(?=[;:]))/gc
        or _pp_die('End of line while parsing parameter key', $line);
      my ($PKey, $PSep) = ($1, $2);
      my ($PName, $PValue, $HasEq);
      if ($PSep eq '=') {
        $PName = _lc($PKey);
        $HasEq = 1;
      }
      else {
        # a bare parameter (vCard 2.1)
        if ($args->{barekeys}) {
          $PName = _lc($PKey);
        }
        else {
          $PName = 'type';
          $PValue = $PKey;
        }
      }
      my $Multi = $MultiParam->{$PName};
      my $Buf = '';
      while (1) {
        if ($line =~ /\G\\(.?)/gcs) {
          $Buf .= _pp_unescape($1, $line);
        }
        elsif ($line =~ /\G\^/gc) {
          $Buf .= _pp_caret(\$line);
        }
        elsif ($line =~ /\G"/gc) {
          while (1) {
            if    ($line =~ /\G"/gc)       { last }
            elsif ($line =~ /\G\\(.?)/gcs) { $Buf .= _pp_unescape($1, $line) }
            elsif ($line =~ /\G\^/gc)      { $Buf .= _pp_caret(\$line) }
            elsif ($Multi and $line =~ /\G,/gc) {
              push @Params, [$PName, $Buf];
              ($Buf, $PValue) = ('', undef);
            }
            elsif ($Multi ? $line =~ /\G([^"\\^,]+)/gc : $line =~ /\G([^"\\^]+)/gc) { $Buf .= $1 }
            else { _pp_die('End of line while parsing quoted value', $line) }
          }
        }
        elsif ($line =~ /\G([:;])/gc) {
          $PValue = $Buf if $HasEq;
          push @Params, [$PName, $PValue];
          last PARAM if $1 eq ':';
          next PARAM;
        }
        elsif ($Multi and $line =~ /\G,/gc) {
          push @Params, [$PName, $HasEq ? $Buf : $PValue];
          ($Buf, $PValue) = ('', undef);
        }
        elsif ($Multi ? $line =~ /\G([^\\^":;,]+)/gc : $line =~ /\G([^\\^":;]+)/gc) {
          $Buf .= $1;
        }
        else {
          _pp_die('End of line while parsing parameter value', $line);
        }
      }
    }
  }

  if (@Params) {
    my %P;
    for (@Params) {
      my ($PName, $PValue) = @$_;
      if    (defined $PValue)    { push @{$P{$PName}}, $PValue }
      elsif ($args->{barekeys})  { push @{$P{$PName}}, undef }
      else                       { push @{$P{type}}, $PName }
    }
    $Prop{params} = \%P;
  }

  # the value: backslash escapes only; multival fields split on ;
  my $Rest = substr($line, pos($line));
  my $Multi = $MultiField->{$Prop{name}};

  # without a backslash there is nothing to unescape
  if (index($Rest, "\\") < 0) {
    if ($Multi) { $Prop{values} = [ length $Rest ? split(/;/, $Rest, -1) : '' ] }
    else        { $Prop{value} = $Rest }
    return \%Prop;
  }

  # a single value unescapes in one pass (a lone backslash at the end
  # escapes nothing, which is an error)
  if (!$Multi) {
    _pp_die('EOF after backslash', $line) if $Rest =~ /(?<!\\)(?:\\\\)*\\\z/;
    $Rest =~ s/\\(.)/($1 eq 'n' or $1 eq 'N') ? "\n" : $1/ges;
    $Prop{value} = $Rest;
    return \%Prop;
  }

  my @Values = ('');
  while ($line =~ /\G(?:\\(.?)|(;)|([^\\;]+))/gcs) {
    if (defined $1) {
      _pp_die('EOF after backslash', $line) if $1 eq '';
      $Values[-1] .= ($1 eq 'n' or $1 eq 'N') ? "\n" : $1;
    }
    elsif (defined $2) { push @Values, '' }
    else               { $Values[-1] .= $3 }
  }
  $Prop{values} = \@Values;

  return \%Prop;
}

sub hash2vcard_pp {
  return join "", map { $_ . ($_[1] // "\n") } hash2vcardlines_pp($_[0]);
}

sub hash2vcardlines_pp {
  # nested as deep as the hash is, which max_depth limits for parsed input
  no warnings 'recursion';
  my $Objects = shift->{objects} // [];

  my @Lines;
  for my $Card (@$Objects) {
    # We group properties in the same group together, track if we've
    #  already output a property
    my %DoneProps;

    my $Props = $Card->{properties};

    # Order the properties
    my @PropKeys = sort {
      ($PropOutputOrder{$a} // 1000) <=> ($PropOutputOrder{$b} // 1000)
        || $a cmp $b
    } keys %$Props;

    # Make sure items in the same group are output together
    my $Groups = $Card->{groups} || do {
      my %Groups;
      for (map { @$_ } values %$Props) {
	push @{$Groups{$_->{group}}}, $_ if _has_group($_);
      }
      \%Groups;
    };

    # Generate output list
    my @OutputProps;
    for my $PropKey (@PropKeys) {
      my @PropVals = @{$Props->{$PropKey}};
      for my $PropVal (@PropVals) {
        next if $DoneProps{"$PropVal"}++;

        push @OutputProps, $PropVal;

        # If it has a group, output all values in that group together
        if (_has_group($PropVal)) {
          push @OutputProps, grep { !$DoneProps{"$_"}++ } @{$Groups->{$PropVal->{group}}};
        }
      }
    }

    # the type is a value, written like one
    my $Type = _uc(_write_value($Card->{type}));
    push @Lines, ("BEGIN:" . $Type);

    for (@OutputProps) {
      # Skip deleted or synthetic properties
      next if $_->{deleted} || $_->{name} eq 'online';

      # a binary value is written as base64, marked ENCODING=b unless
      # it has an encoding already (in the output: the input is left be)
      my $Params = $_->{params} // {};
      if ($_->{binary}) {
        my $E = $Params->{encoding};
        $Params = { %$Params, encoding => ['b'] } unless ref $E ? @$E : defined $E;
      }

      my $LName = $_->{name};
      my $Group = $_->{group};

      # rfc6350 3.3 - it is RECOMMENDED that property and parameter names be upper-case on output.
      my $HasGroup = _has_group($_);
      my $Line = _write_name('property name', $LName, $NameEnds, !$HasGroup);

      # a BEGIN or END line marks a component, so such a property would
      # read back as one (or, in a group, not at all).  Checked on the
      # name as written: without its control characters.
      croak "hash2vcard: property name " . _show($LName) . " can't be written: BEGIN and END mark components"
        if $Line eq 'BEGIN' or $Line eq 'END';

      $Line = _write_name('group', $Group, $NameEnds, 1) . "." . $Line if $HasGroup;

      # in a fixed order (not each: a croak part way through would leave
      # the hash's iterator there, losing parameters from the next call)
      for my $Param (sort {
        ($ParamOutputOrder{$a} // 1000) <=> ($ParamOutputOrder{$b} // 1000)
          || $a cmp $b
      } keys %$Params) {
        my $ParamVals = $Params->{$Param};
        my $PName = _write_name('parameter name', $Param, $ParamEnds);
        for (ref($ParamVals) ? @$ParamVals : $ParamVals) {
          # a bare parameter (barekeys reads EMAIL;HOME as home => [undef])
          if (!defined) {
            $Line .= ";" . $PName;
            next;
          }
          my $PV = ref $_ ? _string('parameter value', $_) : $_; # Modify copy
          # no control characters but TAB and LF (escaped below): other
          # parsers end a line at a bare CR, VT, FF...
          $PV = _clean($PV) if $PV =~ tr/\t\n\x20-\x7e//c;
          # both parsers read a backslash in a parameter value as an
          # escape, so a bare one would eat the next character (a closing
          # quote, say, moving where the value starts)
          $PV =~ s/\\/\\\\/g;
          $PV =~ s/\n/\\N/g if $Param eq 'label';
          $PV =~ s/([\n^"])/'^' . $RFC6868RevMap{$1}/ge;
          $PV = '"' . $PV . '"' if $PV =~ /\W/;
          $Line .= ";" . $PName . "=" . $PV;
        }
      }
      $Line .= ":";

      my $Value = $_->{values} || $_->{value};

      if ($_->{binary}) {
        $Value = encode_base64(_string('binary value', $Value), '');

      } else {
        my @Values = map { my $V = ref($_) ? _string('value', $$_) : $_; $V // '' } ref $Value ? @$Value : $Value;

        # a prefix the caller cut off the value (a URI scheme, say) goes
        # back on before escaping, so it is written as part of the value
        my $ProtoStrip = _string('proto_strip', $_->{proto_strip});
        $Values[0] = $ProtoStrip . ($Values[0] // '') if defined $ProtoStrip and length $ProtoStrip;

        @Values = map {
          my $V = $_; # Modify copy
          # rfc6350 3.4 (v4, assume clarifies many v3 semantics)
          # - a SEMICOLON in a field of such a "compound" property MUST be
          #   escaped with a BACKSLASH character
          # - a COMMA character in one of a field's values MUST be escaped
          #   with a BACKSLASH character
          # - BACKSLASH characters in values MUST be escaped with a BACKSLASH
          #   character.
          $V =~ s/([\,\;\\])/\\$1/g;
          # - NEWLINE (U+000A) characters in values MUST be encoded
          #   by two characters: a BACKSLASH followed by either an 'n' (U+006E)
          #   or an 'N' (U+004E).
          $V =~ s/\n/\\n/g;
          $V;
        } @Values;

        $Value = join ";", @Values;

        # no control characters but TAB (LF is escaped above): other
        # parsers end a line at a bare CR, VT, FF...
        $Value = _clean($Value) if $Value =~ tr/\t\n\x20-\x7e//c;
      }

      $Line .= $Value;

      push @Lines, foldline($Line);
    }

    push @Lines, hash2vcardlines_pp($Card);

    push @Lines, "END:" . $Type;
  }

  return @Lines;
}

# $V, unless it is a reference with no string form of its own: that would be
# written as its address in memory
sub _string {
  my ($What, $V) = @_;
  croak "hash2vcard: $What can't be written: it is a reference"
    if ref $V and !overload::Overloaded($V);
  return $V;
}

sub _has_group { defined $_[0]{group} && length $_[0]{group} }

# A name (of a property, group or parameter) must read back as itself.
# Holding a character that ends it, it would inject a parameter, a value
# or a whole property: that is refused.  Nothing the parser reads holds
# one, so this only refuses names from elsewhere.  Other control
# characters are dropped, as in values.
sub _write_name {
  my ($What, $Name, $Ends, $First) = @_;
  _string($What, $Name) if ref $Name;
  # the usual name, which passes every check below
  return _uc($Name) if $Name =~ /\A[A-Za-z0-9-]+\z/;
  croak "hash2vcard: $What " . _show($Name) . " can't be written: it holds a character that ends it"
    if $Name =~ $Ends;
  # RFC 6350 allows neither in a name.  Other parsers pair quotes across the
  # whole line, so one here moves where they see the parameters end.
  croak "hash2vcard: $What " . _show($Name) . " can't be written: it holds a quote or a backslash"
    if $Name =~ /["\\]/;
  # the first thing on a line can't start with whitespace, or the line
  # would read as folded into the one before.  Checked on the name as
  # written: dropping a control character can leave whitespace first.
  my $N = _clean($Name);
  croak "hash2vcard: $What " . _show($Name) . " can't be written: it starts with whitespace"
    if $First and $N =~ /^[ \t]/;
  return _uc($N);
}

# Without the control characters that are never written (all but TAB and
# LF), and with a space for each NEL, LINE SEPARATOR and PARAGRAPH
# SEPARATOR, where a Unicode-aware reader would end the line.  A space, not
# nothing: in broken UTF-8, dropping one could join up another.
sub _clean {
  my $s = shift;
  $s =~ tr/\x00-\x08\x0b-\x1f\x7f//d;
  if (utf8::is_utf8($s)) {
    $s =~ tr/\x{85}\x{2028}\x{2029}/ /;
  }
  else {
    $s =~ s/\xc2\x85|\xe2\x80[\xa8\xa9]/ /g;
  }
  return $s;
}

# ASCII-only uppercasing, the inverse of _lc: uc would turn a name like
# "straße" into "STRASSE", which reads back as "strasse"
sub _uc { (my $s = shift) =~ tr/a-z/A-Z/; return $s }

# a name for an error message: at most its first 60 characters
sub _show {
  my $Name = shift;
  my $Text = _escape(substr($Name, 0, 60));
  $Text .= '...' if length $Name > 60;
  return "'$Text'";
}

# a value as written: escaped, with no control characters but TAB
sub _write_value {
  my $V = _string('card type', shift // '');
  $V =~ s/([\,\;\\])/\\$1/g;
  $V =~ s/\n/\\n/g;
  return _clean($V);
}

# Fold a line (RFC 6350 3.2): no line over 75 octets, the leading space
# of a continuation line included.  Folds after every escaped newline;
# otherwise at a space past 60 octets if there is one, else as late as
# fits.  Never inside an escape (no line ends with a lone backslash, which
# some parsers mishandle) and never inside a UTF-8 character.  A character
# string is folded as its UTF-8 encoding, and each piece decoded back.
sub foldline {
  my $Line = shift;
  my $Chars = utf8::is_utf8($Line);
  utf8::encode($Line) if $Chars;

  my @Out;
  my $Pos = 0;
  do {
    my $Len = _foldpoint(\$Line, $Pos, @Out ? 74 : 75);
    my $Piece = substr($Line, $Pos, $Len);
    $Pos += $Len;
    utf8::decode($Piece) if $Chars;
    push @Out, (@Out ? " " : "") . $Piece;
  } while ($Pos < length $Line);

  return @Out;
}

# How many octets of $$Ref from $Pos on go on the next line, at most
# $Max.  Always at least one escape or octet, so folding always gets on.
sub _foldpoint {
  my ($Ref, $Pos, $Max) = @_;
  my $Left = length($$Ref) - $Pos;

  my $Window = substr($$Ref, $Pos, $Max + 1);

  # no escape in reach, so no escape to split: as much as fits, or a
  # space past 60, backing off at most 12 octets so as not to split a
  # UTF-8 character (perl's own, past U+10FFFF, are up to 13 octets)
  if ($Window !~ /\\/) {
    return $Left if $Left <= $Max;
    return length $1 if $Window =~ /^(.{60,$Max})(?<![ \t])(?=[ \t])/s;
    my $End = $Max;
    $End-- while $Max - $End < 12 and substr($Window, $End, 1) =~ /[\x80-\xbf]/;
    return substr($Window, $End, 1) =~ /[\x80-\xbf]/ ? $Max : $End;
  }

  # An escape in reach: the window is read as escapes (\ and the next
  # octet) and single octets, from its start, which is never inside an
  # escape.  After the first escaped newline that fits:
  my $Fit = substr($Window, 0, $Max);
  return length $1 if $Fit =~ /^((?:[^\\]|\\.)*?\\[nN])/s;
  return $Left if $Left <= $Max;

  # else at the last space past 60 octets (after something that isn't one)
  return length $1
    if $Window =~ /^((?:[^\\]|\\.)*)(?<![ \t])(?=[ \t])/s and length $1 >= 60;

  # else as late as fits without splitting an escape (a lone backslash at
  # the end of what fits is left for the next line), stepping back off a
  # UTF-8 character's continuation octets
  $Fit =~ /^((?:[^\\]|\\.)*)/s;
  my $Any = length $1;
  my $End = $Any;
  for (1 .. 12) {
    last if substr($$Ref, $Pos + $End, 1) !~ /[\x80-\xbf]/;
    $End--;
    # off the second half of an escape too
    $End-- if substr($Fit, 0, $End) =~ /(?<!\\)(\\+)\z/ and length($1) % 2;
    last if $End <= 0;
  }
  return $End > 0 && substr($$Ref, $Pos + $End, 1) !~ /[\x80-\xbf]/ ? $End : $Any;
}

# }}}

1;
__END__
=head1 NAME

Text::VCardFast - Perl extension for very fast parsing of VCards

=head1 SYNOPSIS

  use Text::VCardFast;

  my $hash = Text::VCardFast::vcard2hash($card, multival => ['adr', 'org', 'n']);
  my $card = Text::VCardFast::hash2vcard($hash, "\r\n");

=head1 DESCRIPTION

Text::VCardFast is designed to parse VCards very quickly compared to
pure-perl solutions.  It has a perl and an XS version of the same API,
accessible as vcard2hash_pp and vcard2hash_c, with the XS version being
preferred.

Why would you care?  We were writing the calendaring code for fastmail.fm,
and it was taking over 6 seconds to draw respond to a request for calendar
data, and the bulk was going to the perl middleware layer - and THAT
profiled down to the vcard parser.

Two of us independently wrote better pure perl implementations, leading to
about a 5 times speedup in each case.  I figured it was worth checking if
XS would be much better.  Here's the benchmark on the v4 example from
Wikipedia:

    Benchmark: timing 10000 iterations of fastxs, pureperl, vcardasdata...
        fastxs:  0 wallclock secs ( 0.16 usr +  0.01 sys =  0.17 CPU) @ 58823.53/s (n=10000)
                (warning: too few iterations for a reliable count)
      pureperl:  1 wallclock secs ( 1.04 usr +  0.00 sys =  1.04 CPU) @ 9615.38/s (n=10000)
    vcardasdata:  8 wallclock secs ( 7.35 usr +  0.00 sys =  7.35 CPU) @ 1360.54/s (n=10000)

(see benchmark/bench.pl in the source tarball for the code)

=head2 EXPORT

  vcard2hash
  hash2vcard

=head2 API

=over

=item Text::VCardFast::vcard2hash($card, %options);

  Options:

  * only_one - A flag which, if true, means parsing will stop after
    extracting a single VCard from the buffer.  This is very useful
    in cases where, for example, a disclaimer has been added after
    a calendar event in an email.

  * multival - A list of property names, in lower case, which will be
    considered to have multiple values.  Instead of having a 'value' field in the hash,
    entries with this key will have a 'values' field containing an
    arrayref of values - even if there is only one value.
    The value is split on semicolon, with escaped semicolons decoded
    correctly within each item.

    Default is the empty list.

  * multiparam - As with values - multiparam is a list of parameter
    names, in lower case, which can have multiple values: their values
    are split on commas, quoted or not.  To see the difference here you
    must consider something like this:

    EMAIL;TYPE="INTERNET,HOME";TYPE=PREF:example@example.com

    If 'multiparam' includes 'type' then the result will be:
    ['INTERNET', 'HOME', 'PREF'], otherwise it will be:
    ['INTERNET,HOME', 'PREF'].

    Default is the empty list.

  * barekeys - if set, then a bare parameter will be considered to be
    a parameter name with an undefined value, rather than being a
    value for the parameter type.

    Consider:

    EMAIL;INTERNET;HOME:example@example.com

    barekeys off:

    {
      name => 'email',
      params => { type => ['INTERNET', 'HOME'] },
      value => 'example@example.com',
    }

    barekeys on:

    {
      name => 'email',
      params => { internet => [undef], home => [undef] },
      value => 'example@example.com',
    }

    default is barekeys off.

  * max_depth - the deepest that BEGIN ... END components may nest
    (1 allows only top-level components).  Input nested deeper is
    refused: vcard2hash dies with an error containing "Components nested
    too deep".  The C parser recurses once per level, so without a limit
    hostile input could exhaust the stack and kill the process.

    Default (also used for 0, a negative number or anything that isn't a
    number) is $Text::VCardFast::MAX_DEPTH, which is 64.  A fraction is
    truncated, and a larger value is clamped to 1000
    ($Text::VCardFast::HARD_MAX_DEPTH).

  The input is a scalar containing VFILE text, as per RFC 6350 or the various
  earlier RFCs it replaces.  If the perl unicode flag is set on the scalar,
  then it will be propagated to the output values (and to the hash keys);
  if not, they are bytes, as the input is.

  NUL bytes and CR characters are removed from the input before parsing,
  so a bare CR is never kept in a value.  Input with no LF followed by a
  non-space character is first read as CR-separated lines.

  The output is a hash reference.  If the source text holds any components
  it has a single key 'objects', an array of all the top-level cards;
  otherwise it is empty.  Properties outside any component are dropped.

  Each object has the following keys:
  * type - the text after BEGIN: and END: of the card (lower cased)
  * properties - a hash from name to array of instances within the card;
    always there, if empty.
  * objects - an array of sub cards within the card; only there if the
    card has any.

  Properties are a hash with the following keys:
  * group - optional - if the property name was 'foo.bar', this will be
    foo (lower cased).
  * name - a copy of the hash key that pointed to this property, so that
    this hash can be used without keeping the key around too
  * params - a hash of the parameters on the entry.  This is everything from
    the ; to the :
  * value - the decoded value, everything after the ':'.  For a multival
    field there is instead a 'values' key, holding an array of the
    ;-separated parts.

  On malformed input vcard2hash dies, so call it in an eval.
  vcard2hash_c dies with "error <reason> at line N char M: <context>",
  vcard2hash_pp with "<reason>: <line>"; the reasons are the same.  Both
  quote only part of a long line, with anything but printable ASCII
  written as \x{..}.

  vcard2hash is vcard2hash_c.  vcard2hash_pp takes the same options and
  reads the same grammar, giving the same result (t/Consistency.t checks
  this), but is several times slower.

  Decoding is done where possible, including RFC 6868 handling of ^.

  All names, both entry names and parameter names, are lowercased where the
  RFC says they are not case significant.  This means that all hash keys are
  lowercase within this API, as are card types.

  Values, on the other hand, are left in their original case even where the
  RFC says they are case insignificant - due to the increased complexity of
  tracking which version what parameters are in effect.

=item Text::VCardFast::hash2vcard($hash, $eol)

  The inverse operation (as much as possible!)

  Given a hash with an 'objects' key in it, output a scalar string containing
  the VCARD representation.  Lines are separated with the $eol string given,
  or the default "\n".  Use "\r\n" for files going to caldav/carddav servers.

  In the inverse of the above case, where names are case insignificant, they
  are generated in UPPERCASE in the card, for maximum compatibility with
  other implementations.

  The output reads back as what was given, whatever the values hold,
  apart from the control characters and line separators described below
  (and a comma in a parameter value is written as it is, so reading back
  with that parameter in multiparam splits the value there).
  hash2vcard croaks if a property name or group contains CR, LF, ':', ';'
  or '.', if a parameter name contains CR, LF, '=', ';' or ':', or if the
  name that starts a line begins with a space or tab: written out, such a
  name would end early and inject what follows it.  It croaks on a '"' or
  '\' in any name, because other parsers disagree on where such a name
  ends.  It also croaks on a
  property named BEGIN or END (in any case), which would read back as
  the start or end of a component.  Other control
  characters (and DEL) are dropped from names and values (and a name is
  checked as it is without them); TAB is kept,
  and LF in a value is written as \n.  U+0085, U+2028 and U+2029, which
  some readers take as the end of a line, are each written as a space (a
  byte string is read as UTF-8 to find them).  vcard2hash accepts some names that
  hash2vcard refuses ("\x01END", say), so call hash2vcard in an eval too if
  the hash came from untrusted input.  A parameter value of undef is
  written as a bare parameter (;HOME), as barekeys reads it.
  Parameters are written TYPE first, then PREF, then the rest in
  alphabetical order.  Names and the card type are upper-cased as ASCII
  only (as they are lower-cased on reading), so non-ASCII ones read back
  as themselves.

  A property with a true 'binary' key has its value written as base64,
  with ENCODING=b added unless it has an encoding parameter already.
  The hash given is not changed.

  A property's 'proto_strip', if set, is put back on the front of its
  value (of the first, for a multival property) before it is escaped:
  for a caller that cut a URI scheme such as "tel:" off the value.
  Properties with a true 'deleted' key, or named 'online', are skipped.

  Lines are folded to at most 75 octets (of UTF-8), the leading space of
  a continuation included: after every escaped newline, otherwise at a
  space past 60 octets if there is one, never inside an escape or a
  UTF-8 character.

=back

=head1 EXAMPLES

  For more examples see the t/cases directory in the tarball, which contains
  some sample VCARDs and JSON dumps of the hash representation.

  BEGIN:VCARD
  KEY;PKEY=PVALUE:VALUE
  KEY2:VALUE2
  END:VCARD

  {
  'objects' => [
    {
      'type' => 'vcard',
      'properties' => {
        'key2' => [
          {
            'value' => 'VALUE2',
            'name' => 'key2'
          }
        ],
        'key' => [
          {
            'params' => {
              'pkey' => [
                'PVALUE'
              ]
            },
            'value' => 'VALUE',
            'name' => 'key'
          }
        ]
      }
    }
  ]
  }

  BEGIN:VCARD
  BEGIN:SUBCARD
  KEY:VALUE
  END:SUBCARD
  END:VCARD

  {
  'objects' => [
    {
      'objects' => [
        {
          'type' => 'subcard',
          'properties' => {
            'key' => [
              {
                'value' => 'VALUE',
                'name' => 'key'
              }
            ]
          }
        }
      ],
      'type' => 'vcard',
      'properties' => {}
    }
  ]
  }

  BEGIN:VCARD
  GROUP1.KEY:VALUE
  GROUP1.KEY2:VALUE2
  GROUP2.KEY:VALUE
  END:VCARD

  {
  'objects' => [
    {
      'type' => 'vcard',
      'properties' => {
        'key2' => [
          {
            'group' => 'group1',
            'value' => 'VALUE2',
            'name' => 'key2'
          }
        ],
        'key' => [
          {
            'group' => 'group1',
            'value' => 'VALUE',
            'name' => 'key'
          },
          {
            'group' => 'group2',
            'value' => 'VALUE',
            'name' => 'key'
          }
        ]
      }
    }
  ]
  }


=head1 SEE ALSO

There is a similar module Text::VFile::asData on CPAN, but it is much
slower and doesn't do as much decoding.

Code is stored on github at

https://github.com/brong/Text-VCardFast/

=head1 AUTHOR

Bron Gondwana, E<lt>brong@fastmailteam.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright 2014-2026 Fastmail Pty Ltd.

This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself; that is, either the GNU General
Public License as published by the Free Software Foundation (version 1,
or at your option any later version), or the Artistic License.

See L<http://dev.perl.org/licenses/> and the LICENSE file included with
this distribution for more information.

=cut
