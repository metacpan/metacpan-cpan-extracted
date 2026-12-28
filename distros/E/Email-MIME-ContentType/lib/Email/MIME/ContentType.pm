use v5.12.0;
use warnings;
package Email::MIME::ContentType 1.030;
# ABSTRACT: Parse and build a MIME Content-Type or Content-Disposition Header

use Carp;
use Encode 2.87 qw(encode find_mime_encoding);
use Exporter 5.57 'import';
use Text::Unidecode;

# If set, generate both foo*0=x and foo=x versions. -- rjbs, 2022-08-24
our $PRE_2231_FORM = 1;

our @EXPORT = qw(parse_content_type parse_content_disposition build_content_type build_content_disposition);

#pod =head1 SYNOPSIS
#pod
#pod   use Email::MIME::ContentType;
#pod
#pod   # Content-Type: text/plain; charset="us-ascii"; format=flowed
#pod   my $ct = 'text/plain; charset="us-ascii"; format=flowed';
#pod   my $data = parse_content_type($ct);
#pod
#pod   $data = {
#pod     type       => "text",
#pod     subtype    => "plain",
#pod     attributes => {
#pod       charset => "us-ascii",
#pod       format  => "flowed"
#pod     }
#pod   };
#pod
#pod   my $ct_new = build_content_type($data);
#pod   # text/plain; charset=us-ascii; format=flowed
#pod
#pod
#pod   # Content-Type: application/x-stuff;
#pod   #  title*0*=us-ascii'en'This%20is%20even%20more%20;
#pod   #  title*1*=%2A%2A%2Afun%2A%2A%2A%20;
#pod   #  title*2="isn't it!"
#pod   my $ct = q(application/x-stuff;
#pod    title*0*=us-ascii'en'This%20is%20even%20more%20;
#pod    title*1*=%2A%2A%2Afun%2A%2A%2A%20;
#pod    title*2="isn't it!");
#pod   my $data = parse_content_type($ct);
#pod
#pod   $data = {
#pod     type       => "application",
#pod     subtype    => "x-stuff",
#pod     attributes => {
#pod       title => "This is even more ***fun*** isn't it!"
#pod     }
#pod   };
#pod
#pod
#pod   # Content-Disposition: attachment; filename=genome.jpeg;
#pod   #   modification-date="Wed, 12 Feb 1997 16:29:51 -0500"
#pod   my $cd = q(attachment; filename=genome.jpeg;
#pod     modification-date="Wed, 12 Feb 1997 16:29:51 -0500");
#pod   my $data = parse_content_disposition($cd);
#pod
#pod   $data = {
#pod     type       => "attachment",
#pod     attributes => {
#pod       filename            => "genome.jpeg",
#pod       "modification-date" => "Wed, 12 Feb 1997 16:29:51 -0500"
#pod     }
#pod   };
#pod
#pod   my $cd_new = build_content_disposition($data);
#pod   # attachment; filename=genome.jpeg; modification-date="Wed, 12 Feb 1997 16:29:51 -0500"
#pod
#pod =cut

our $STRICT_PARAMS = 1;

my $ct_default = 'text/plain; charset=us-ascii';

my $re_token = qr/[\x21\x23-\x27\x2A\x2B\x2D\x2E\x30-\x39\x41-\x5A\x5E-\x7E]+/; # US-ASCII except SPACE, CTLs and tspecials ()<>@,;:\\"/[]?=

# To check whether a whole string is made of token characters, we look for a
# character that isn't one.  Checking with /^(?:$re_token)*$/ backtracks
# quadratically on a long string with a non-token character at its end, and
# its $ allowed a trailing newline.  (CVE-2026-120614)
my $re_nontoken_char = qr/[^\x21\x23-\x27\x2A\x2B\x2D\x2E\x30-\x39\x41-\x5A\x5E-\x7E]/;
my $re_token_non_strict = qr/([\x00-\x08\x0B\x0C\x0E-\x1F\x7E-\xFF]+|$re_token)/; # allow CTLs and above ASCII

my $re_qtext = qr/[\x01-\x08\x0B\x0C\x0E-\x1F\x21\x23-\x5B\x5D-\x7E\x7F]/; # US-ASCII except CR, LF, white space, backslash and quote
my $re_quoted_pair = qr/\\[\x00-\x7F]/;
my $re_quoted_string = qr/"((?:[ \t]*(?:$re_qtext|$re_quoted_pair))*[ \t]*)"/;

my $re_qtext_non_strict = qr/[\x80-\xFF]|$re_qtext/;
my $re_quoted_pair_non_strict = qr/\\[\x00-\xFF]/;
my $re_quoted_string_non_strict = qr/"((?:[ \t]*(?:$re_qtext_non_strict|$re_quoted_pair_non_strict))*[ \t]*)"/;

my $re_charset = qr/[!"#\$%&'+\-0-9A-Z\\\^_`a-z\{\|\}~]+/;
my $re_language = qr/[A-Za-z]{1,8}(?:-[0-9A-Za-z]{1,8})*/;
my $re_exvalue = qr/($re_charset)?'(?:$re_language)?'(.*)/;

sub parse_content_type {
  my $ct = shift;

  # If the header isn't there or is empty, give default answer.
  return parse_content_type($ct_default) unless length $ct;

  _unfold_lines($ct);
  _clean_comments($ct);

  # It is also recommend (sic.) that this default be assumed when a
  # syntactically invalid Content-Type header field is encountered.
  unless ($ct =~ s/^($re_token)\/($re_token)//) {
    unless ($STRICT_PARAMS and $ct =~ s/^($re_token_non_strict)\/($re_token_non_strict)//) {
      carp "Invalid Content-Type '$ct'";
      return parse_content_type($ct_default);
    }
  }

  my ($type, $subtype) = (lc $1, lc $2);

  _clean_comments($ct);
  $ct =~ s/\s+$//;

  my $attributes = {};
  if ($STRICT_PARAMS and length $ct and $ct !~ /^;/) {
    carp "Missing semicolon before first Content-Type parameter '$ct'";
  } else {
    $attributes = _process_rfc2231(_parse_attributes($ct));
  }

  return {
    type       => $type,
    subtype    => $subtype,
    attributes => $attributes,

    # This is dumb.  Really really dumb.  For backcompat. -- rjbs,
    # 2013-08-10
    discrete   => $type,
    composite  => $subtype,
  };
}

my $cd_default = 'attachment';

sub parse_content_disposition {
  my $cd = shift;

  return parse_content_disposition($cd_default) unless length $cd;

  _unfold_lines($cd);
  _clean_comments($cd);

  unless ($cd =~ s/^($re_token)//) {
    unless ($STRICT_PARAMS and $cd =~ s/^($re_token_non_strict)//) {
      carp "Invalid Content-Disposition '$cd'";
      return parse_content_disposition($cd_default);
    }
  }

  my $type = lc $1;

  _clean_comments($cd);
  $cd =~ s/\s+$//;

  my $attributes = {};
  if ($STRICT_PARAMS and length $cd and $cd !~ /^;/) {
    carp "Missing semicolon before first Content-Disposition parameter '$cd'";
  } else {
    $attributes = _process_rfc2231(_parse_attributes($cd));
  }

  return {
    type       => $type,
    attributes => $attributes,
  };
}

my $re_invalid_for_quoted_value = qr/[\x00-\x08\x0A-\x1F\x7F-\xFF]/; # non-US-ASCII and CTLs without SPACE and TAB
my $re_escape_extended_value = qr/[\x00-\x20\x7F-\xFF\*'%()<>@,;:\\"\/\[\]?=]/; # non-US-ASCII, SPACE, CTLs, *'% and tspecials ()<>@,;:\\"/[]?=

sub build_content_type {
  my $ct = shift;

  croak 'Missing Content-Type \'type\' parameter' unless exists $ct->{type};
  croak 'Missing Content-Type \'subtype\' parameter' unless exists $ct->{subtype};

  croak 'Invalid Content-Type \'type\' parameter' if $ct->{type} =~ $re_nontoken_char;
  croak 'Invalid Content-Type \'subtype\' parameter' if $ct->{subtype} =~ $re_nontoken_char;

  croak 'Too long Content-Type \'type\' and \'subtype\' parameters' if length($ct->{type}) + length($ct->{subtype}) > 76;

  my ($extra) = grep !/(?:type|subtype|attributes)/, sort keys %{$ct};
  croak "Extra Content-Type '$extra' parameter" if defined $extra;

  my $ret = $ct->{type} . '/' . $ct->{subtype};
  my $attrs = exists $ct->{attributes} ? _build_attributes($ct->{attributes}) : '';
  $ret .= "; $attrs" if length($attrs);
  return $ret;
}

sub build_content_disposition {
  my $cd = shift;

  croak 'Missing Content-Type \'type\' parameter' unless exists $cd->{type};

  croak 'Invalid Content-Type \'type\' parameter' if $cd->{type} =~ $re_nontoken_char;

  croak 'Too long Content-Type \'type\' parameter' if length($cd->{type}) > 77;

  my ($extra) = grep !/(?:type|attributes)/, sort keys %{$cd};
  croak "Extra Content-Type '$extra' parameter" if defined $extra;

  my $ret = $cd->{type};
  my $attrs = exists $cd->{attributes} ? _build_attributes($cd->{attributes}) : '';
  $ret .= "; $attrs" if length($attrs);
  return $ret;
}

sub _build_attributes {
  my $attributes = shift;

  my $ret = '';

  foreach my $key (sort keys %{$attributes}) {
    my $value = $attributes->{$key};
    my $ascii_value = $value;
    my @continuous_value;
    my $extended_value_charset;

    croak "Invalid attribute '$key'" if $key =~ /$re_escape_extended_value/; # complement to attribute-char in 8bit space
    croak "Undefined attribute '$key'" unless defined $value;

    if ($value =~ /\P{ASCII}/) {
      $ascii_value = unidecode($value);
      $ascii_value =~ s/\P{ASCII}/_/g;
      @continuous_value = map { encode('UTF-8', $_) } split //, $value;
      $extended_value_charset = 'UTF-8';
    }

    if ($ascii_value =~ $re_nontoken_char or $ascii_value =~ /'/) {
      if ($ascii_value =~ /$re_invalid_for_quoted_value/) {
        @continuous_value = split //, $value unless @continuous_value;
        $ascii_value =~ s/[\n\r]/ /g;
        $ascii_value =~ s/$re_invalid_for_quoted_value/_/g;
      }
      $ascii_value =~ s/(["\\])/\\$1/g;
      $ascii_value = "\"$ascii_value\"";
    }

    if (length($key) + length($ascii_value) > 75) { # length(" $key=$ascii_value;") > 78
      croak "Too long attribute '$key'" if length($key) > 71; # length(" $key=...;") > 78
      my $pos = $ascii_value =~ /"$/ ? 71 : 72;
      substr($ascii_value, $pos - length($key), length($ascii_value) + length($key) - 72, '...');
      @continuous_value = split //, $value unless @continuous_value;
    }

    if (@continuous_value) {
      my $needs_quote;
      unless (defined $extended_value_charset) {
        $needs_quote = 1 if grep { $_ =~ $re_nontoken_char or $_ =~ /'/ } @continuous_value;

        # A value that can't go in a quoted string is percent-encoded as an
        # RFC 2231 extended value instead, which is never quoted.
        if ($needs_quote and grep /$re_invalid_for_quoted_value/, @continuous_value) {
          $extended_value_charset = 'US-ASCII';
          $needs_quote = 0;
        }
      }

      my $add_param_len = 4; # for '; *='
      if (defined $extended_value_charset) {
        $_ =~ s/($re_escape_extended_value)/sprintf('%%%02X', ord($1))/eg foreach @continuous_value;
        substr($continuous_value[0], 0, 0, "$extended_value_charset''");
        $add_param_len += 1; # for '*' - charset
      } elsif ($needs_quote) {
        $_ =~ s/(["\\])/\\$1/g foreach @continuous_value;
        $add_param_len += 2; # for quotes
      }

      if ($value =~ /\P{ASCII}/ and length(my $oneparameter = "; $key*=" . join '', @continuous_value) <= 78) {
         $ret .= $oneparameter;
      } else {
        my $buf = '';
        my $count = 0;
        foreach (@continuous_value) {
          if (length($key) + length($count) + length($buf) + length($_) + $add_param_len > 78) {
            $buf = "\"$buf\"" if $needs_quote;
            my $parameter = "; $key*$count";
            $parameter .= '*' if defined $extended_value_charset;
            $parameter .= "=$buf";
            croak "Too long attribute '$key'" if length($parameter) > 78;
            $ret .= $parameter;
            $buf = '';
            $count++;
          }
          $buf .= $_;
        }
        if (length($buf)) {
          $buf = "\"$buf\"" if $needs_quote;
          my $parameter = "; $key*$count";
          $parameter .= '*' if defined $extended_value_charset;
          $parameter .= "=$buf";
          croak "Too long attribute '$key'" if length($parameter) > 78;
          $ret .= $parameter;
        }
      }
    }

    if (! @continuous_value || $PRE_2231_FORM) {
      $ret .= "; $key=$ascii_value";
    }
  }

  substr($ret, 0, 2, '') if length $ret;
  return $ret;
}

sub _unfold_lines {
  $_[0] =~ s/(?:\r\n|[\r\n])(?=[ \t])//g;
}

# Remove the whitespace and comments at the start of $_[0], and return true
# if there was any whitespace.
sub _clean_comments {
  local $_ = $_[0];
  pos($_) = 0;
  my $ret = _skip_comments();
  substr($_[0], 0, pos($_), '') if pos($_);
  return $ret;
}

# The name that two spellings of the same parameter share: an RFC 2231
# section number without leading zeros, and no "*" after it.
sub _canonical_attribute {
  my ($attribute) = @_;
  return $attribute unless $attribute =~ m/^(.*)\*([0-9]+)\*?$/;
  my ($attr, $sec) = ($1, $2);
  $sec =~ s/\A0+(?=.)//;
  return "$attr*$sec";
}

sub _process_rfc2231 {
  my ($attribs) = @_;
  my %cont;
  my %encoded;

  # An empty extended value, like "filename*=", says nothing, so it doesn't
  # replace a plain value.
  delete @$attribs{
    grep { /\*\z/ and !/\*[0-9]+\*\z/ and !length($attribs->{$_} // '') }
    keys %$attribs
  };

  # A name with "**", like "boundary**", isn't RFC 2231.  Taking one "*" off
  # it would make it collide with the name it looks like, so we leave it
  # alone.
  carp "Malformed RFC 2231 'boundary' parameter name; ignoring it"
    if grep { /\Aboundary\*\*/ } keys %$attribs;

  # As with a repeated parameter, readers differ on which of a plain and an
  # RFC 2231 boundary to use, so we warn.  (CVE-2026-120618)
  carp "Both plain and RFC 2231 'boundary' parameters; using the RFC 2231 one"
    if exists $attribs->{boundary} and grep { /\Aboundary\*(?!\*)/ } keys %$attribs;

  # ...and likewise for a single extended boundary* and boundary* sections.
  carp "Both 'boundary*' and RFC 2231 'boundary' sections"
    if exists $attribs->{'boundary*'} and grep { /\Aboundary\*[0-9]/ } keys %$attribs;

  foreach (keys %{$attribs}) {
    next unless $_ =~ m/^(.*)\*([0-9]+)\*?$/;
    my ($attr, $sec) = ($1, $2);
    next if $attr =~ /\*\z/;
    $sec =~ s/\A0+(?=.)//;
    $cont{$attr}->{$sec} = $attribs->{$_} // '';
    $encoded{$attr} = 1 if $_ =~ m/\*$/;
    delete $attribs->{$_};
  }

  foreach (keys %cont) {
    my $key = $_;
    $key .= '*' if $encoded{$_};
    # Compare section numbers as strings, by length first: they have no
    # leading zeros, and a numeric sort would make very long ones equal.
    $attribs->{$key} = join '', @{$cont{$_}}{
      sort { length $a <=> length $b or $a cmp $b } keys %{$cont{$_}}
    };
  }

  foreach (keys %{$attribs}) {
    next unless $_ =~ m/^(.*)\*$/;
    my $key = $1;
    next if $key =~ /\*\z/;
    my ($charset, $value) = ('', $attribs->{$_} // '');

    # An extended value must start with charset'language', but when it
    # doesn't, we take it as it is, after decoding %XX, as Python's email
    # package does.  Readers may still differ on such a boundary, so we warn.
    if ($value =~ m/^$re_exvalue$/) {
      ($charset, $value) = ($1, $2);
    } elsif ($key eq 'boundary') {
      carp "Extended 'boundary' parameter has no charset; using it as it is";
    }

    $value =~ s/%([0-9A-Fa-f]{2})/pack('C', hex($1))/eg;
    if (length $charset) {
      my $enc = find_mime_encoding($charset);
      if (defined $enc) {
        $value = $enc->decode($value);
      } else {
        carp "Unknown charset '$charset' in attribute '$key' value";
      }
    }
    $attribs->{$key} = $value;
    delete $attribs->{$_};
  }

  return $attribs;
}

# _parse_attributes, _extract_attribute_value, and _skip_comments walk along
# $_ with \G and pos, rather than removing what they've parsed from the front
# of $_ with s/^...//.  A successful match keeps a copy-on-write snapshot of
# the string it matched, so removing text from the front of the string then
# copies the whole rest of it.  Doing that once per parameter took time
# quadratic in the number of parameters.  (CVE-2026-120617)
sub _parse_attributes {
  local $_ = shift;
  substr($_, 0, 0, '; ') if length $_ and $_ !~ /^;/;
  pos($_) = 0;
  my $attribs = {};
  my %spelling;
  my $no_quoted_string_before = 0;

  while (pos($_) < length $_) {
    /\G;/gc or $STRICT_PARAMS and do {
      carp "Missing semicolon before parameter '" . substr($_, pos) . "'";
      return $attribs;
    };

    _skip_comments();

    unless (pos($_) < length $_) {
      # Some mail software generates a Content-Type like this:
      # "Content-Type: text/plain;"
      # RFC 1521 section 3 says a parameter must exist if there is a
      # semicolon.
      carp "Extra semicolon after last parameter" if $STRICT_PARAMS;
      return $attribs;
    }

    my $attribute;
    if (/\G($re_token)=/gc) {
      $attribute = lc $1;
    } else {
      if ($STRICT_PARAMS) {
        carp "Illegal parameter '" . substr($_, pos) . "'";
        return $attribs;
      }
      if (/\G($re_token_non_strict)=/gc) {
        $attribute = lc $1;
      } else {
        unless (/\G([^;=\s]+)\s*=/gc) {
          carp "Cannot parse parameter '" . substr($_, pos) . "'";
          return $attribs;
        }
        $attribute = lc $1;
      }
    }

    _skip_comments();
    my $value = _extract_attribute_value(\$no_quoted_string_before);

    # Readers differ on which of two boundary parameters to use: we use the
    # last, and some others use the first, so they split the message into
    # different parts.  Until we decide what to do about that, we warn.
    # (CVE-2026-120618)
    #
    # An RFC 2231 section can be spelled more than one way: foo*1, foo*01 and
    # foo*1* are all section 1 of foo.  Two spellings of one section would
    # both reach _process_rfc2231, which would pick between them in hash
    # order, so we keep only the last, as for a repeated parameter.
    my $name = _canonical_attribute($attribute);
    if (defined(my $earlier = $spelling{$name})) {
      carp "Duplicate '$attribute' parameter; using the last one"
        if $name =~ /\Aboundary(?:\*|\z)/;
      delete $attribs->{$earlier};
    }
    $spelling{$name} = $attribute;

    $attribs->{$attribute} = $value;
    _skip_comments();
  }

  return $attribs;
}

# In non-strict mode, a '"' that doesn't start a valid quoted string is taken
# as a plain character, and the next '"' is tried.  Each try can scan to the
# end of the header, so trying at every '"' would take time quadratic in the
# length of a value like '"\"\"\...'.  But a backslash pairs with the
# character after it wherever a scan starts, so if no quoted string starts at
# one '"', none starts at any '"' before the point where that scan stopped.
# $$no_quoted_string_before holds that point, for the rest of the header.
sub _extract_attribute_value { # EXPECTS $_ AND MOVES pos($_)
  my ($no_quoted_string_before) = @_;
  my $value;
  while (pos($_) < length $_) {
    my $may_quote = pos($_) >= $$no_quoted_string_before;
    if (/\G($re_token)/gc) {
      $value .= $1;
    } elsif ($may_quote and /\G$re_quoted_string/gc) {
      my $sub = $1;
      $sub =~ s/\\(.)/$1/g;
      $value .= $sub;
    } elsif ($STRICT_PARAMS) {
      my $char = substr $_, pos, 1;
      carp "Unquoted '$char' not allowed";
      return;
    } elsif (/\G($re_token_non_strict)/gc) {
      $value .= $1;
    } elsif ($may_quote and /\G$re_quoted_string_non_strict/gc) {
      my $sub = $1;
      $sub =~ s/\\(.)/$1/g;
      $value .= $sub;
    } elsif ($may_quote and substr($_, pos, 1) eq '"') {
      # This scan matches what $re_quoted_string_non_strict allows inside the
      # quotes, without backtracking, and stops where that regex failed.
      my $start = pos($_);
      /\G"(?:[\x01-\x09\x0B\x0C\x0E-\x21\x23-\x5B\x5D-\xFF]|\\[\x00-\xFF])*/gc;
      $$no_quoted_string_before = pos($_);
      pos($_) = $start;
    }

    my $erased = _skip_comments();
    last if pos($_) >= length $_ or substr($_, pos, 1) eq ';';
    if ($STRICT_PARAMS) {
      my $char = substr $_, pos, 1;
      carp "Extra '$char' found after parameter";
      return;
    }

    if ($erased) {
      # Sometimes semicolon is missing, so check for = char
      last if /\G(?=$re_token_non_strict=)/gc;
      $value .= ' ';
    }

    $value .= substr $_, pos, 1;
    pos($_) = pos($_) + 1;
  }
  return $value;
}

# This is _clean_comments, but for use on $_ at pos($_).
sub _skip_comments { # EXPECTS $_ AND MOVES pos($_)
  my $ret = /\G\s+/gc;
  while (/\G\(/gc) {
    my $level = 1;
    while ($level and /\G(?:[^()\\]+|\\.?|([()]))/gcs) {
      next unless defined $1;
      $level += $1 eq '(' ? 1 : -1;
    }
    carp "Unbalanced comment" if $level != 0 and $STRICT_PARAMS;
    $ret = 1 if /\G\s+/gc;
  }
  return $ret;
}

1;

#pod =func parse_content_type
#pod
#pod This routine is exported by default.
#pod
#pod This routine parses email content type headers according to section 5.1 of RFC
#pod 2045 and also RFC 2231 (Character Set and Parameter Continuations).  It returns
#pod a hash as above, with entries for the C<type>, the C<subtype>, and a hash of
#pod C<attributes>.
#pod
#pod For backward compatibility with a really unfortunate misunderstanding of RFC
#pod 2045 by the early implementors of this module, C<discrete> and C<composite> are
#pod also present in the returned hashref, with the values of C<type> and C<subtype>
#pod respectively.
#pod
#pod =func parse_content_disposition
#pod
#pod This routine is exported by default.
#pod
#pod This routine parses email Content-Disposition headers according to RFC 2183 and
#pod RFC 2231.  It returns a hash as above, with entries for the C<type>, and a hash
#pod of C<attributes>.
#pod
#pod =func build_content_type
#pod
#pod This routine is exported by default.
#pod
#pod This routine builds email Content-Type header according to RFC 2045 and RFC 2231.
#pod It takes a hash as above, with entries for the C<type>, the C<subtype>, and
#pod optionally also a hash of C<attributes>.  It returns a string representing
#pod Content-Type header.  Non-ASCII attributes are encoded to UTF-8 according to
#pod Character Set section of RFC 2231.  Attribute which has more then 78 ASCII
#pod characters is split into more attributes accorrding to Parameter Continuations
#pod of RFC 2231.
#pod
#pod For compatibility reasons with clients which do not support RFC 2231, output
#pod string contains also truncated ASCII version of any too long or non-ASCII
#pod attribute.  Encoding to ASCII is done via Text::Unidecode module.  This
#pod behavior can cause confusion by 2231-compatible MIME implementations, and can
#pod be disabled by setting C<$Email::MIME::ContentType::PRE_2231_FORM> to false.
#pod
#pod =func build_content_disposition
#pod
#pod This routine is exported by default.
#pod
#pod This routine builds email Content-Disposition header according to RFC 2182 and
#pod RFC 2231.  It takes a hash as above, with entries for the C<type>, and
#pod optionally also a hash of C<attributes>.  It returns a string representing
#pod Content-Disposition header.  Non-ASCII or too long attributes are handled in
#pod the same way like in L<build_content_type function|/build_content_type>.
#pod
#pod =head1 WARNINGS
#pod
#pod This is not a valid content-type header, according to both RFC 1521 and RFC
#pod 2045:
#pod
#pod   Content-Type: type/subtype;
#pod
#pod If a semicolon appears, a parameter must.  C<parse_content_type> will carp if
#pod it encounters a header of this type, but you can suppress this by setting
#pod C<$Email::MIME::ContentType::STRICT_PARAMS> to a false value.  Please consider
#pod localizing this assignment!
#pod
#pod Same applies for C<parse_content_disposition>.
#pod
#pod =cut

__END__

=pod

=encoding UTF-8

=head1 NAME

Email::MIME::ContentType - Parse and build a MIME Content-Type or Content-Disposition Header

=head1 VERSION

version 1.030

=head1 SYNOPSIS

  use Email::MIME::ContentType;

  # Content-Type: text/plain; charset="us-ascii"; format=flowed
  my $ct = 'text/plain; charset="us-ascii"; format=flowed';
  my $data = parse_content_type($ct);

  $data = {
    type       => "text",
    subtype    => "plain",
    attributes => {
      charset => "us-ascii",
      format  => "flowed"
    }
  };

  my $ct_new = build_content_type($data);
  # text/plain; charset=us-ascii; format=flowed


  # Content-Type: application/x-stuff;
  #  title*0*=us-ascii'en'This%20is%20even%20more%20;
  #  title*1*=%2A%2A%2Afun%2A%2A%2A%20;
  #  title*2="isn't it!"
  my $ct = q(application/x-stuff;
   title*0*=us-ascii'en'This%20is%20even%20more%20;
   title*1*=%2A%2A%2Afun%2A%2A%2A%20;
   title*2="isn't it!");
  my $data = parse_content_type($ct);

  $data = {
    type       => "application",
    subtype    => "x-stuff",
    attributes => {
      title => "This is even more ***fun*** isn't it!"
    }
  };


  # Content-Disposition: attachment; filename=genome.jpeg;
  #   modification-date="Wed, 12 Feb 1997 16:29:51 -0500"
  my $cd = q(attachment; filename=genome.jpeg;
    modification-date="Wed, 12 Feb 1997 16:29:51 -0500");
  my $data = parse_content_disposition($cd);

  $data = {
    type       => "attachment",
    attributes => {
      filename            => "genome.jpeg",
      "modification-date" => "Wed, 12 Feb 1997 16:29:51 -0500"
    }
  };

  my $cd_new = build_content_disposition($data);
  # attachment; filename=genome.jpeg; modification-date="Wed, 12 Feb 1997 16:29:51 -0500"

=head1 PERL VERSION

This library should run on perls released even a long time ago.  It should
work on any version of perl released in the last five years.

Although it may work on older versions of perl, no guarantee is made that the
minimum required version will not be increased.  The version may be increased
for any reason, and there is no promise that patches will be accepted to
lower the minimum required perl.

=head1 FUNCTIONS

=head2 parse_content_type

This routine is exported by default.

This routine parses email content type headers according to section 5.1 of RFC
2045 and also RFC 2231 (Character Set and Parameter Continuations).  It returns
a hash as above, with entries for the C<type>, the C<subtype>, and a hash of
C<attributes>.

For backward compatibility with a really unfortunate misunderstanding of RFC
2045 by the early implementors of this module, C<discrete> and C<composite> are
also present in the returned hashref, with the values of C<type> and C<subtype>
respectively.

=head2 parse_content_disposition

This routine is exported by default.

This routine parses email Content-Disposition headers according to RFC 2183 and
RFC 2231.  It returns a hash as above, with entries for the C<type>, and a hash
of C<attributes>.

=head2 build_content_type

This routine is exported by default.

This routine builds email Content-Type header according to RFC 2045 and RFC 2231.
It takes a hash as above, with entries for the C<type>, the C<subtype>, and
optionally also a hash of C<attributes>.  It returns a string representing
Content-Type header.  Non-ASCII attributes are encoded to UTF-8 according to
Character Set section of RFC 2231.  Attribute which has more then 78 ASCII
characters is split into more attributes accorrding to Parameter Continuations
of RFC 2231.

For compatibility reasons with clients which do not support RFC 2231, output
string contains also truncated ASCII version of any too long or non-ASCII
attribute.  Encoding to ASCII is done via Text::Unidecode module.  This
behavior can cause confusion by 2231-compatible MIME implementations, and can
be disabled by setting C<$Email::MIME::ContentType::PRE_2231_FORM> to false.

=head2 build_content_disposition

This routine is exported by default.

This routine builds email Content-Disposition header according to RFC 2182 and
RFC 2231.  It takes a hash as above, with entries for the C<type>, and
optionally also a hash of C<attributes>.  It returns a string representing
Content-Disposition header.  Non-ASCII or too long attributes are handled in
the same way like in L<build_content_type function|/build_content_type>.

=head1 WARNINGS

This is not a valid content-type header, according to both RFC 1521 and RFC
2045:

  Content-Type: type/subtype;

If a semicolon appears, a parameter must.  C<parse_content_type> will carp if
it encounters a header of this type, but you can suppress this by setting
C<$Email::MIME::ContentType::STRICT_PARAMS> to a false value.  Please consider
localizing this assignment!

Same applies for C<parse_content_disposition>.

=head1 AUTHORS

=over 4

=item *

Simon Cozens <simon@cpan.org>

=item *

Casey West <casey@geeknest.com>

=item *

Ricardo Signes <cpan@semiotic.systems>

=back

=head1 CONTRIBUTORS

=for stopwords Hank Leininger Matthew Green Pali Ricardo Signes Thomas Szukala

=over 4

=item *

Hank Leininger <hlein@korelogic.com>

=item *

Matthew Green <mrg@eterna.com.au>

=item *

Pali <pali@cpan.org>

=item *

Ricardo Signes <rjbs@semiotic.systems>

=item *

Ricardo Signes <rjbs@users.noreply.github.com>

=item *

Thomas Szukala <ts@abusix.com>

=back

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2004 by Simon Cozens.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
