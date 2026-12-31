package RT::Extension::ClickToCopy;

use v5.20;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use re ();

our $VERSION = '0.01';

# Not loaded inside of RT when running the unit tests.
if ( RT->can('AddJavaScript') ) {
    RT->AddJavaScript('rt-extension-clicktocopy.js');
    RT->AddStyleSheets('rt-extension-clicktocopy.css');
}

=head1 NAME

RT::Extension::ClickToCopy - Copy ticket numbers and other values with one click

=head1 DESCRIPTION

Define regular expressions in RT's configuration, and every piece of text in
RT's web interface that matches one of them can be copied to the clipboard
with a single click.

For example, if another system assigns you incidents with numbers like
C<INC0012345>, configure a pattern for them and the number becomes clickable
wherever it shows up: in ticket subjects, search results, messages in the
ticket history, custom field values and so on. Matching values have a dotted
underline and are highlighted on mouse over.

=head1 RT VERSION

Works with RT 6.0.

=head1 INSTALLATION

=over

=item C<perl Makefile.PL>

=item C<make>

=item C<make install>

May need root permissions.

=item Edit your F</opt/rt6/etc/RT_SiteConfig.pm>

Add this line:

    Plugin('RT::Extension::ClickToCopy');

and configure your patterns, see L</CONFIGURATION>.

=item Clear your mason cache

    rm -rf /opt/rt6/var/mason_data/obj

=item Restart your webserver

=back

=head1 CONFIGURATION

=over

=item C<$ClickToCopyPatterns>

An arrayref of regular expressions. Nothing is clickable until you set it.

    Set( $ClickToCopyPatterns, [
        qr/\bINC\d+\b/,
        qr/\bCVE-\d{4}-\d{4,}\b/i,
    ] );

The complete match is copied. Patterns can also be plain strings, in which
case single quotes keep the backslashes intact: C<'\bINC\d+\b'>.

If matches of several patterns overlap, the one starting first wins, and the
longest one if they start at the same position.

=back

=head2 Supported syntax

The patterns are evaluated by the browser, so they have to be valid in both
Perl and JavaScript. Everyday syntax (character classes, quantifiers, groups,
alternations, C<\b>, C<\d>, C<\w>, C<\s>, look-ahead and look-behind) works the
same in both. The modifiers C</i>, C</m> and C</s> are supported.

Patterns using the C</x> or C</n> modifiers or Perl-only syntax (such as
C<\A>, C<\z>, C<\h>, C<\p{...}>, C<[[:alpha:]]>, C<(?i)>, possessive
quantifiers, or a C<qr//> interpolated into another one) are skipped, and an
error is written to RT's log.

Avoid patterns with nested quantifiers like C<(a+)+>: they can freeze the
browser on unfortunate input.

=head1 NOTES

=over

=item *

When a value is part of a link, such as a subject in search results, clicking
the value copies it and clicking the rest of the link follows it. If the value
is the entire link, use the ticket id next to it, or Ctrl+click (Cmd+click on a
Mac) to open the link in a new tab.

=item *

Menus, buttons, form fields and the message editor are left alone.

=item *

A value is only found if it isn't split up by formatting: C<INC123> with only
the digits in bold does not match. For the same reason C<^> and C<$> refer to
such an uninterrupted run of text and not to the entire subject or message.

=item *

The patterns are sent to the browser of every logged in user, including
unprivileged ones using the self service interface.

=back

=head1 METHODS

=head2 ConvertPattern

Takes a C<qr//> object or string and converts it for use in JavaScript.
Returns a hashref with the keys C<source> and C<flags>, or C<undef> and an
error message if the pattern is not supported.

=cut

sub ConvertPattern ( $class, $pattern ) {
    return ( undef, 'pattern is empty' )
      unless defined $pattern && length $pattern;

    my ( $source, $modifiers ) = ( $pattern, '' );
    if ( re::is_regexp($pattern) ) {
        ( $source, $modifiers ) = re::regexp_pattern($pattern);
    }
    elsif ( ref $pattern ) {
        return ( undef,
            'pattern is neither a regular expression nor a string' );
    }
    elsif ( !eval { qr/$pattern/; 1 } ) {
        return ( undef, "invalid regular expression: $@" );
    }

    return ( undef, "modifier /$1 is not supported" )
      if $modifiers =~ /([xn])/;

    if ( my $syntax = _perl_only_syntax($source) ) {
        return ( undef, "'$syntax' is not supported in JavaScript" );
    }

    # The others (/a, /u, /l, /p) have no JavaScript counterpart, and are
    # partly added implicitly by perl.
    return { source => $source, flags => join '', $modifiers =~ /[ims]/g };
}

# JavaScript silently gives a different meaning to most of these instead of
# rejecting them (\A matches a literal "A"), so the browser can't tell us.
sub _perl_only_syntax ($source) {
    $source =~ s/\\\\/_/g;
    return $1 if $source =~ /(\\(?:[AzZGKQEULXRNhHpPaego]|x\{))/;

    $source =~ s/\\./_/gs;
    return $1 if $source =~ /(\[:\^?\w+:\])/;

    $source =~ s/\[\^?\]?[^\]]*\]/_/g;
    return $1 if $source =~ /(\(\?(?![:=!]|<[=!A-Za-z_]).?)/s;
    return $1 if $source =~ /(\(\*)/;
    return $1 if $source =~ /([*+?}]\+)/;

    return;
}

=head2 Patterns

Returns an arrayref of all usable patterns in C<$ClickToCopyPatterns>, as
returned by L</ConvertPattern>. Unsupported ones are logged once per process.

=cut

sub Patterns ($class) {
    state %logged;

    my $config = RT->Config->Get('ClickToCopyPatterns');
    return [] unless defined $config;

    my @patterns;
    for my $pattern ( ref $config eq 'ARRAY' ? @$config : $config ) {
        my ( $converted, $error ) = $class->ConvertPattern($pattern);
        if ($converted) {
            push @patterns, $converted;
            next;
        }

        my $name = $pattern // 'undef';
        RT->Logger->error("Skipping '$name' in \$ClickToCopyPatterns: $error")
          unless $logged{$name}++;
    }
    return \@patterns;
}

=head1 AUTHOR

Christian Mehlmauer

=head1 LICENSE AND COPYRIGHT

This is free software, licensed under version 3 of the GNU General Public
License.

=cut

1;
