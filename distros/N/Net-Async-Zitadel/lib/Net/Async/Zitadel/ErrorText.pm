package Net::Async::Zitadel::ErrorText;

# ABSTRACT: What of a request and its answer goes into an error

use strict;
use warnings;

our $VERSION = '0.002';

use URI;

# Form and JSON fields of a request whose values are secrets.
my @FORM_SECRETS = qw(
    client_secret token access_token refresh_token id_token assertion
    client_assertion password code code_verifier subject_token actor_token
    device_code
);

sub form_secrets {
    my (%form) = @_;
    return grep { defined && !ref } @form{@FORM_SECRETS};
}

sub body_secrets {
    my ($data) = @_;
    my @secrets;
    if (ref $data eq 'HASH') {
        for my $key (keys %$data) {
            my $value = $data->{$key};
            if (ref $value) { push @secrets, body_secrets($value) }
            elsif ($key =~ /(?:secret|password|privateKey|assertion)\z|\Atoken\z/i) {
                push @secrets, $value;
            }
        }
    }
    elsif (ref $data eq 'ARRAY') {
        push @secrets, map { body_secrets($_) } @$data;
    }
    return @secrets;
}

# The escapes a server can wrap a secret in, and what each one stands for.
my %ENTITY = ( amp => '&', lt => '<', gt => '>', quot => '"', apos => "'" );
my %BACKSLASH = ( n => "\n", r => "\r", t => "\t", '"' => '"', '\\' => '\\', '/' => '/' );

my @DECODINGS = (
    # URL-encoded, without and with "+" for a space
    [ qr/%[0-9A-Fa-f]{2}/, sub { chr hex substr $_[0], 1 } ],
    [ qr/%[0-9A-Fa-f]{2}|\+/, sub { $_[0] eq '+' ? ' ' : chr hex substr $_[0], 1 } ],
    # JSON string escapes
    [ qr/\\(?:u[0-9A-Fa-f]{4}|["\\\/nrt])/, sub {
        length $_[0] == 2 ? $BACKSLASH{ substr $_[0], 1 } : chr hex substr $_[0], 2;
    } ],
    # HTML entities
    [ qr/&(?:amp|lt|gt|quot|apos|#[0-9]{1,6}|#[xX][0-9A-Fa-f]{1,5});/, sub {
        my $name = substr $_[0], 1, -1;
        return $ENTITY{$name} if exists $ENTITY{$name};
        return chr($name =~ /\A#[xX](.*)/ ? hex $1 : substr $name, 1);
    } ],
);

# The text with one kind of escape decoded, and for each piece of it where it
# came from: [ start in the view, start in the text, length in the view,
# length in the text ].
sub _view {
    my ($text, $escape, $decode) = @_;
    my $view = '';
    my $done = 0;
    my @pieces;
    while ($text =~ /$escape/g) {
        my ($from, $to) = ($-[0], $+[0]);
        if ($from > $done) {
            push @pieces, [ length $view, $done, $from - $done, $from - $done ];
            $view .= substr $text, $done, $from - $done;
        }
        my $char = $decode->(substr $text, $from, $to - $from);
        push @pieces, [ length $view, $from, length $char, $to - $from ];
        $view .= $char;
        $done = $to;
    }
    return unless @pieces;
    push @pieces, [ length $view, $done, length($text) - $done, length($text) - $done ];
    $view .= substr $text, $done;
    return ($view, \@pieces);
}

# The piece of a view that holds its character at $at.
sub _piece {
    my ($pieces, $at) = @_;
    my ($low, $high) = (0, $#$pieces);
    while ($low < $high) {
        my $middle = int(($low + $high + 1) / 2);
        if ($pieces->[$middle][0] <= $at) { $low = $middle }
        else                              { $high = $middle - 1 }
    }
    return $pieces->[$low];
}

# Where in the text the characters $from to $to - 1 of a view stand.
sub _in_text {
    my ($pieces, $from, $to) = @_;
    return [ $from, $to ] unless $pieces;
    my $first = _piece($pieces, $from);
    my $last  = _piece($pieces, $to - 1);
    return [
        $first->[2] == $first->[3] ? $first->[1] + $from - $first->[0] : $first->[1],
        $last->[2] == $last->[3] ? $last->[1] + $to - $last->[0] : $last->[1] + $last->[3],
    ];
}

# No more of a text than this is looked at or kept, which bounds the time.
my $LIMIT = 64 * 1024;

# How long the form of one byte of a secret can be: "&#x00FC;", "\u00fc" and
# "%C3" are all within this.
my $LONGEST_FORM = 10;

# Every secret is searched as a plain string, as characters and as UTF-8
# bytes, in the text as it is and in each decoding of it: the time taken
# grows with the length of the text. What the finds cover is replaced,
# overlapping finds as one.
sub redact {
    my ($text, @secrets) = @_;
    return $text if !defined $text || ref $text;

    my %needles;
    for my $secret (grep { defined && length } @secrets) {
        my $bytes = $secret;
        utf8::encode($bytes);
        @needles{ $secret, $bytes } = ();
    }

    my $cut = length $text > $LIMIT;
    substr($text, $LIMIT) = '' if $cut;

    my @found;
    for my $decoding (undef, @DECODINGS) {
        my ($view, $pieces) = $decoding ? _view($text, @$decoding) : ($text);
        next unless defined $view;
        for my $needle (keys %needles) {
            # An occurrence that starts inside the one before it only makes
            # that range longer.
            my ($start, $end);
            my $at = index $view, $needle;
            while ($at >= 0) {
                if (defined $end && $at < $end) {
                    $end = $at + length $needle;
                }
                else {
                    push @found, _in_text($pieces, $start, $end) if defined $end;
                    ($start, $end) = ($at, $at + length $needle);
                }
                $at = index $view, $needle, $at + 1;
            }
            push @found, _in_text($pieces, $start, $end) if defined $end;
        }
    }
    my @ranges;
    for my $range (sort { $a->[0] <=> $b->[0] } @found) {
        if (@ranges && $range->[0] < $ranges[-1][1]) {
            $ranges[-1][1] = $range->[1] if $range->[1] > $ranges[-1][1];
        }
        else {
            push @ranges, [@$range];
        }
    }
    if ($cut) {
        # A secret that the limit cuts in two is not found. Drop as much of
        # the end as its longest form is long; a find that reaches into that
        # part is kept as a whole.
        my ($longest) = sort { $b <=> $a } map({ length } keys %needles), 0;
        my $keep = length($text) - $LONGEST_FORM * $longest;
        $keep = 0 if $keep < 0;
        @ranges = grep { $_->[0] < $keep } @ranges;
        $keep = $ranges[-1][1] if @ranges && $ranges[-1][1] > $keep;
        substr($text, $keep) = '';
    }
    for my $range (reverse @ranges) {
        substr($text, $range->[0], $range->[1] - $range->[0]) = '[redacted]';
    }
    return $text;
}

# What is said about a body that must not be quoted: a successful answer can
# hold tokens and client secrets.
sub summary {
    my ($response, $body) = @_;
    my $type = eval { $response->header('Content-Type') };
    $type = 'unknown' unless defined $type;
    $type =~ s/\s*;.*//s;
    return $response->status_line . ', Content-Type ' . $type
        . ', length ' . length($body // '');
}

# What is said about a redirect that is not followed: the origin it points
# to, without userinfo, path and query.
sub redirect_note {
    my ($response, $url) = @_;
    my $location = eval { $response->header('Location') };
    my $origin;
    if (defined $location) {
        eval {
            my $uri = URI->new_abs($location, $url);
            my $host = $uri->host;
            $host = "[$host]" if $host =~ /:/;
            my $port = $uri->port;
            $port = $port == $uri->default_port ? '' : ":$port";
            $origin = lc($uri->scheme) . '://' . $host . $port;
        };
    }
    return 'redirect' . (defined $origin ? " to $origin" : '') . ' not followed';
}

# Whether two URLs have the same scheme, host and port.
sub same_origin {
    my @origin = map {
        my $uri = URI->new("$_");
        join ' ', map { lc($_ // '') } $uri->scheme,
            eval { ($uri->host, $uri->port) };
    } @_;
    return $origin[0] eq $origin[1];
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::ErrorText - What of a request and its answer goes into an error

=head1 VERSION

version 0.002

=head1 DESCRIPTION

Internal helpers of L<Net::Async::Zitadel>. A successful answer that is not JSON is
described by status, content type and length. An error answer is quoted with
the secrets of the request replaced by C<[redacted]>.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-net-async-zitadel/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
