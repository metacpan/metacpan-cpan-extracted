package Text::Chump;

use strict;
use warnings;
use vars qw($VERSION);
use Tie::IxHash;
use URI::Find;
use Carp;
use Scalar::Util qw(weaken);

$VERSION = "1.10";

=pod

=head1 NAME

Text::Chump - a module for parsing Chump like syntax

=head1 SYNOPSIS

	use Text::Chump;

	my $tc = Text::Chump->new();

	$tc->chump('[all mine!|http://thegestalt.org]');
	# returns <a href='http://thegestalt.org'>all mine!</a>

	$tc->chump('+[all mine!|http://thegestalt.org]');
	# returns <img src='http://thegestalt.org' alt='all mine!'>

	$tc->chump('http://thegestalt.org');
	# returns <a href='http://thegestalt.org'>http://thegestalt.org</a>

	$tc->chump('[all mine!|http://thegestalt.org]', { format => 'markdown' });
	# returns [all mine!](http://thegestalt.org)

	my $tc = Text::Chump->new({images=>0});

	$tc->chump('+[all mine!|http://thegestalt.org]');
	# returns '+[all mine!|http://thegestalt.org]'

	sub foo {
		my ($url, $label) = @_;

		return "$label ($url)";
	}

	$tc->install('link',\&foo);
	$tc->chump('[foo|http://bar.com]');
	# returns 'foo (http://bar.com)'

	sub quirka {
		my ($opts, $match, $label) = @_;

		return "<a href="blog.cgi?entry=$match">$label</a>";

	}

	$tc->install('link',\$quirka,'\d+');
	$tc->chump('[stuff|4444]');
	# returns "<a href="blog.cgi?entry=4444">stuff</a>"

=head1 DESCRIPTION

Chump is an IRC bot that allows people to post links and comments 
onto a website from within an IRC Channel. Some people call this a blog 
but I hate that term. Hate it. *HATE IT*! ... *cough* ... so I'll avoid 
it from now on.

The Chump is based on an original idea by Bijan Parsia. Bijan wrote a bot in Squeak
called DiaWebLogBot, which powers the Monkeyfist Daily Churn and subsequently
Useful Inc. "stole all his good ideas". Therefore  The Chump syntax is derived
and extended from diaweblogbot.

The bot was available from B<http://usefulinc.com/chump/> and the original page
that used this form of markup was B<http://pants.heddley.com>. Neither is online
any more, but the Internet Archive has copies from 2003:
L<http://web.archive.org/web/20031205015852/http://usefulinc.com:80/chump/> and
L<http://web.archive.org/web/20031227231522/http://pants.heddley.com:80/>.

The items which are displayed on the page can have a special format. These,
in turn get marked up as HTML (by default). Essentially this provides a simple 
markup language. Yes - they could have used XML and been fully buzzword compliant 
(it uses XML in the backend if that's any help) but they didn't.

Since then the syntax has been appropriated by a number of projects including one 
of my own, so, like the good little code that I am, it all went in a module.

Which I may as well release because somebody else wants to release a module which 
depends on it and it might be useful to someone else.

Alternatives to this module include B<Text::WikiFormat> and B<HTML::FromText> 
although they do subtly different things. In fact you could probably chain them 
together - especially B<HTML::FromText> with uri set to 0.

=head1 SYNTAX

Chump markup has three forms: links, images and bare URLs. Anything else
is left as it is.

A URL here is anything L<URI::Find> recognises with a scheme, such as
C<http://foobar.com>, C<https://...>, C<ftp://...> or C<mailto:...>;
C<www.foobar.com> on its own is not one.

=over 4

=item * Links :

  [text|url]

Turns the text into a link to the URL. So

  They also have [another site|http://foobar.com]

makes the words "another site" a link to http://foobar.com. The URL can
come first or last, so C<[http://foobar.com|another site]> does the same,
and on its own, C<[http://foobar.com]>, it is its own text. A middle part,
as in C<[text|middle|url]>, is passed to handlers but not used by the
default one. If neither the first nor the last part is a URL, the markup
is left as written.

=item * Images :

  +[http://url.of.image.com/image.jpg]

An inline image. Text before the URL becomes its alt text, which is
considered a good thing to provide:

  +[This is the alt text|http://url.of.image.com/image.jpg]

and a URL in the middle makes the image a link to it:

  +[This is the alt text|http://foobar.com|http://url.of.image.com/image.jpg]

As with links, the image URL can come first or last.

=item * Urls :

  http://foobar.com

A URL anywhere else in the text becomes a link to itself.

=item * Escapes :

  [a \] in a label|http://foobar.com]

Inside markup, C<\]>, C<\[>, C<\|> and C<\\> stand for C<]>, C<[>, C<|>
and C<\>, so a label or alt text can contain them. Other backslashes, and
any outside markup, are left as they are. Brackets that balance, as in
C<[a [b] c|http://foobar.com]>, need no escaping.

=item * Other types :

I<new_type> adds markup with a marker of your own in front of the C<[>,
in the way C<+> marks an image.

=back

The syntax comes from the Chump bot's manual, which is now only in the
Internet Archive at
L<http://web.archive.org/web/20031205022623/http://usefulinc.com:80/chump/MANUAL.txt>.

=head1 METHODS

=head2 new <opts>

Can take a hashref of options. I<chump> takes the same options, for one
call. They are:

=over 4

=item * target :

The target for links, such as C<_blank>. Default: none, so links have no
C<target> attribute.

=item * border :

The width of the border around images, as in C<border='1'>. Default: 0.

=item * links :

Whether to turn link markup into links. Default: 1 (yes).

=item * images :

Whether to turn image markup into images. Default: 1 (yes).

=item * urls :

Whether to turn bare URLs into links. Default: 1 (yes).

=item * I<name>s :

For each type added with I<new_type>, whether to process it, for example
C<percents> for a type called C<percent>. Default: 1 (yes).

=item * escape :

Whether to HTML-escape the text, labels, alt text, URLs and target, so
that markup in the text can't get into the output. Off by default; see
L</SECURITY>. Only used for HTML output.

=item * format :

What to turn the markup into: C<html> (the default), C<markdown> or
C<text>. In Markdown a link is C<[label](url)>, a bare URL C<< <url> >>
and an image C<![alt](url)>, wrapped in a link if it has one. As plain
text a link is C<label (url)>, a bare URL is left as it is and an image
is C<alt (url)>. I<target> and I<border> only apply to HTML. Any other
value makes I<new> or I<chump> die.

=back

=cut

# standard set up stuff
sub new {
    my $class = shift;
    my $self  = { %{ shift || {} } };
    _check_format( $self->{format} );

    $self->{plugins} = {};
    $self->{types}   = {
        'link' => 'link',
        '+'    => 'image',
        'url'  => 'url',
    };

    bless $self, $class;

    # we'll be macthing between '[' and ']'
    $self->{_mc} = $self->_make_matcher();

    # Default handlers. They hold a weak reference, so that the object
    # doesn't refer to itself and can be freed.
    my $weak = $self;
    weaken($weak);
    $self->install( 'link',  sub { $weak->chump_link(@_) } );
    $self->install( 'image', sub { $weak->chump_image(@_) } );
    $self->install( 'url',   sub { $weak->chump_url(@_) } );

    return $self;

}

=pod

=head2 new_type [name] [char] [coderef] <regexp>

Installs a new type so that if the parser comes across

	$char[stuff|nonsense] 

then the parts  will be passed to the coderef in the 
normal way. C<$char> must be a single character that isn't a letter, a
digit, C<[> or C<]>; anything else makes I<new_type> die. If you pass
in a regexp then that will be used to determine the match, just like if you install a
new handler.

In order to turn off handling of the new type pass in

	$opt->{"${name}s"} = 0;

as the options to I<chump()>. So

	my $text = 'foo bar %[foo|http://quux.com]';

	$mc->new_type('percent','%', sub { return $_[1] });
	$mc->chump($text);
	
returns 

	'foo bar http://quux.com'

but

        my $text = 'foo bar %[foo|http://quux.com]';

        $mc->new_type('percent','%', sub { return $_[1] }, 'foo');
        $mc->chump($text);	

returns

	'foo bar foo'

but

        my $text = 'foo bar %[foo|http://quux.com]';

        $mc->new_type('percent','%', sub { return $_[1] }, 'foo');
        $mc->chump($text, { 'percents' => 0 });

returns

	'foo bar %[foo|http://quux.com]'

So that's all clear then :)

=cut

sub new_type {
    my ( $self, $name, $char, $code, $regexp ) = @_;

    croak "The marker for a new type must be one character that isn't a letter, a digit, '[' or ']'"
        unless defined $char && length $char == 1 && $char !~ /^[a-zA-Z\d\[\]]$/;

    $self->{types}->{$char} = $name;
    $self->{_mc}            = $self->_make_matcher();
    $self->{"${name}s"}     = 1;
    $self->install( $name, $code, $regexp );

}

sub _make_matcher {
    my ($self) = @_;

    my $regexp = "";
    foreach my $key ( keys %{ $self->{types} } ) {
        next if length $key != 1;
        next if $key =~ m!^[a-zA-Z\d]$!;
        $regexp .= quotemeta $key;
    }

    # the start of some markup: an optional type marker, then [
    return length $regexp ? qr/[$regexp]?\[/ : qr/\[/;

}

=pod 

=head2 chump [text] <opts>

Takes some text to munge and returns it, fully chumped. Can optionally take
a hashref with the same options as I<new>, which then apply to this text
only; options it leaves out come from I<new>.

=cut

# the real work
sub chump {

    # get the text, remembering that we may not actually be passed anything
    my $self = shift;
    my $text = shift;
    $text = "" unless defined $text;
    my $opts = { %{ shift || {} } };

    # set up options
    my $border = ( defined $self->{border} ) ? $self->{border} : 0;
    $opts->{border} = $border                    unless defined $opts->{border};
    $opts->{border} = "border='$opts->{border}'" unless $opts->{border} =~ /border/i;
    $opts->{escape} = $self->{escape}            unless defined $opts->{escape};
    $opts->{format} = $self->{format}            unless defined $opts->{format};
    $opts->{format} = 'html'                     unless defined $opts->{format};
    _check_format( $opts->{format} );
    $opts->{escape} = 0 unless $opts->{format} eq 'html';

    # (urgh)

    foreach my $val ( values %{ $self->{types} } ) {
        my $tmp = ( defined $self->{"${val}s"} ) ? $self->{"${val}s"} : 1;
        $opts->{"${val}s"} = $tmp unless defined $opts->{"${val}s"};
    }

    # One URI::Find for this call, for chump_url to use. local puts things
    # back afterwards, so the object doesn't keep a closure that refers to it.
    local $self->{_finder} = $self->_url_finder($opts);

    # get all our tokens
    my @tokens = $self->_get_tokens($text);

    # pre declare
    my $return;

    # for each token we've got, decide ...
TOKEN: foreach my $token (@tokens) {

        my $orig = $token;

        # is it a bracket match? and if so is it an image ...
        if ( $token =~ s/^([^\[]{0,1})\[(.*)\]$/$2/ ) {

            my $type = $1 || 'link';

            my $typename = $self->{types}->{$type};

            unless ( defined $typename && $opts->{"${typename}s"} ) {
                $return .= $opts->{escape} ? $self->escape_html($orig) : $orig;
                next TOKEN;
            }

            my @parts = _split_parts($token);

            # check to see if there's a user defined regexp
            if ( _has_output( my $tmp = $self->_do_regexp_plugins( $typename, $opts, @parts ) ) ) {
                $return .= $tmp;
                next TOKEN;
            }

            # if not then work out which one is the image url,
            # the label and the optional link url
            my ( $url, $label, $link ) =
                $self->_order_params( sub { $self->is_url( $_[0] ) }, @parts );

            # check to see if there's a user defined regexp
            if (
                _has_output(
                    my $tmp = $self->_do_normal_plugins( $typename, $opts, $url, $label, $link )
                )
                )
            {
                $return .= $tmp;
                next TOKEN;
            }

            # otherwise return the original
            $return .= $opts->{escape} ? $self->escape_html($orig) : $orig;

            # otherwise it's plain text
        } else {

            # check to see if there's a user defined regexp
            if ( _has_output( my $tmp = $self->_do_regexp_plugins( 'url', $opts, $orig ) ) ) {
                $return .= $tmp;
                next TOKEN;
            }

            # check to see if there's a user defined regexp
            if ( _has_output( my $tmp = $self->_do_normal_plugins( 'url', $opts, $orig ) ) ) {
                $return .= $tmp;
                next TOKEN;
            }

            $return .= $opts->{escape} ? $self->escape_html($orig) : $orig;

        }
    }

    # return the whole caboodle
    return $return;
}

=head2 install [type] [coderef] <regexp>

if you pass in either 'image', 'link' or 'url' and a valid coderef 
then that code ref will be called on the original sting instead of the
default behaviour.

This is useful for outputting something other than HTML.

And, in a special, one time only offer, if optionally you pass in 
a regexp then you can add your own handlers. So, for example, if you 
did :

	$tc->install('link', sub { return 'foo' }, '\d{4}');
	print $tc->chump('[test|1234]'); # prints "foo"

However you regexps are checked in reverse order they're put in so if
you then do :

	$tc->install('link', sub { return 'bar' }, '\d{5}');

then :

	print $tc->chump('[test|1234]');  # prints "foo"
	print $tc->chump('[test|12345]'); # prints "bar"

Note: all regexps are assumed to be case insensitive. 

If you want to monkey around with the ordering post install then the IxHash 
object that they're installed in can be found in 

	$tc->{plugins}->{[name]}->{regexp}

For a link or and image the values passed to the coderef are a hashref of 
options then the match then the label and then optionally a middle value.

If no label is passed then it will be set to the same value as the link.

So for these

	[foo|bar|http://thegestalt.org]
	[http://thegestaltorg|bar|foo]

a sub will be passed

	my ($opt, $link, $label, $middle) = @_;
	
	# $opt    = hashref of options
	# $link   = http://thegestalt.org
	# $label  = foo
	# $middle = bar

and for

	[http://thegestalt.org]

you'll get

        # $opt    = hashref of options
        # $link   = http://thegestalt.org
        # $label  = http://thegestalt.org
        # $middle = undef

For a url you'll only get passed an opt and the original string.

I<install> dies if it isn't given a type name and a coderef.

=cut

sub install {

    my ( $self, $name, $code, $regexp ) = @_;

    croak "install must be called as a method"  unless ref $self;
    croak "install needs the name of a type"    unless defined $name && length $name;
    croak "install needs a coderef for '$name'" unless ref $code eq 'CODE';

    if ( defined $regexp ) {
        $self->{plugins}->{$name}->{regexp} = Tie::IxHash->new()
            unless defined $self->{plugins}->{$name}->{regexp};

        $self->{plugins}->{$name}->{regexp}->Unshift( $regexp => $code );
    } else {
        $self->{plugins}->{$name}->{default} = $code;
    }
}

sub _get_tokens {
    my $self = shift;
    my $text = shift;
    $text = "" unless defined $text;

    my $start = $self->{_mc};
    my @tokens;

    # Find the first start of markup, then the ] that balances its [,
    # counting any brackets nested inside and skipping escaped ones. If the
    # first [ is never closed, the rest of the text is plain.
    while ( $text =~ /$start/g ) {
        my $begin = $-[0];
        my $depth = 1;
        while ( $depth && $text =~ /(\\.|[\[\]])/gs ) {
            next if length $1 == 2;    # an escaped character
            $depth += $1 eq '[' ? 1 : -1;
        }
        last if $depth;

        my $end = pos $text;
        push @tokens, substr( $text, 0, $begin ), substr( $text, $begin, $end - $begin );
        $text = substr( $text, $end );
    }

    # whatever is left, which is all of it if there was no markup
    push @tokens, $text;

    return @tokens;
}

=pod

=head2 _order_params [function] [@params]

Given a function and an array of params it will return the first 
parameter that matches the function. 

The order that it checks in is last element of the array and then 
the first element.

Why this weird order? Because it's more natural to write

	[foo|http://bar.com]

or, at least, that seems to be the behaviour I've observed.

A typical function would look like this

	sub {
		return $_[0] =~ /\d+/;
	}

=cut

sub _order_params {
    my ( $self, $function, @parts ) = @_;

    return unless @parts;

    my $one = shift @parts;
    my $two = pop @parts;

    my ( $first, $second );

    if ( $function->($one) ) {
        $first  = $one;
        $second = $two;
    } elsif ( defined $two && $function->($two) ) {
        $first  = $two;
        $second = $one;
    } else {
        return undef;
    }

    return ( $first, $second, @parts );
}

sub _do_regexp_plugins {
    my ( $self, $type, $opts, @parts ) = @_;

    return undef unless defined $self->{plugins}->{$type}->{regexp};

    foreach my $re ( $self->{plugins}->{$type}->{regexp}->Keys() ) {
        my ( $match, $label, $middle ) =
            $self->_order_params( sub { return $_[0] =~ m!$re!i }, @parts );
        next            unless defined $match;
        $label = $match unless defined $label;

        my $tmp;
        eval {
            $tmp =
                $self->{plugins}->{$type}->{regexp}->FETCH($re)->( $opts, $match, $label, $middle );
        };
        return $tmp unless $@;
        carp "Text::Chump $type plugin for /$re/ died: $@";
    }

    return undef;

}

sub _do_normal_plugins {
    my ( $self, $type, $opts, $match, $label, $middle ) = @_;

    return undef unless defined $match;
    return undef unless defined $self->{plugins}->{$type}->{default};

    $label = $match unless defined $label;
    my $tmp;
    eval { $tmp = $self->{plugins}->{$type}->{default}( $opts, $match, $label, $middle ); };
    return $tmp unless $@;
    carp "Text::Chump $type plugin died: $@";
    return undef;
}

=pod

=head2 Default handlers

These methods are what I<chump> uses for links, images and URLs unless
you I<install> something else. A plugin can call them, for example to
wrap the usual output, and a subclass can override them.

Before 1.10 they were only documented with a leading underscore
(I<_chump_link> and so on); those names still work.

=head2 chump_link [opts] [url] [label]

The default action for links. Calls I<make_link>.

=cut

sub chump_link {
    my ( $self, $opts, $url, $label ) = @_;

    $label = $self->escape_html($label) if $opts->{escape};
    $label = _markdown_text($label) if ( $opts->{format} || '' ) eq 'markdown' && defined $label;
    return $self->make_link( $url, $label, $opts );
}

=pod

=head2 chump_image [opts] [url] [label] <link>

The default action for images.

Returns

	<img src='$url' alt='$label' title='$label' $opts->{border} />

wrapped in a link to C<$link> by I<make_link> if that is a URL.

=cut

sub chump_image {
    my ( $self, $opts, $url, $label, $link ) = @_;

    $opts->{border} = "" unless defined $opts->{border};
    $url            = "" unless defined $url;
    $label          = "" unless defined $label;
    $link           = "" unless defined $link;
    ( $url, $label ) = map { $self->escape_html($_) } $url, $label if $opts->{escape};

    my $format = $opts->{format} || 'html';
    my $img =
          $format eq 'markdown' ? '![' . _markdown_text($label) . '](' . _markdown_url($url) . ')'
        : $format eq 'text'     ? "$label ($url)"
        :                         "<img src='$url' alt='$label' title='$label' $opts->{border} />";
    $img = $self->make_link( $link, $img, $opts ) if length $link and $self->is_url($link);
    return $img;
}

=pod 

=head2 chump_url [opts] [text]

The default action for plain text: calls I<make_link> for each URL in it,
if C<< $opts->{urls} >> is true.

=cut 

sub chump_url {
    my ( $self, $opts, $text ) = @_;
    my $escape = $opts->{escape} ? sub { $self->escape_html(shift) } : undef;
    unless ( $opts->{urls} && $text !~ /^\+?\[.*\]$/ ) {
        return $escape ? $escape->($text) : $text;
    }
    my $finder = $self->{_finder} || $self->_url_finder($opts);
    $finder->find( \$text, $escape ? $escape : () );
    return $text;
}

=pod

=head2 make_link [link] [text] <opts>

Returns

	<a href='$link' target='$target'>$text</a>

where the target comes from C<< $opts->{target} >> or the object's
I<target> option, and is left out if neither is set.

=cut

# create a link including setting the target
sub make_link {
    my ( $self, $link, $text ) = @_;

    $link = "" unless defined $link;
    $text = "" unless defined $text;

    my $opts = $_[3] || {};

    my $format = $opts->{format} || 'html';
    if ( $format eq 'markdown' ) {
        return $text eq $link ? "<$link>" : "[$text](" . _markdown_url($link) . ')';
    } elsif ( $format eq 'text' ) {
        return $text eq $link ? $link : "$text ($link)";
    }

    my $target = ( defined $self->{target} ) ? $self->{target} : undef;
    $target = $opts->{target} if defined $opts->{target};

    ( $link, $target ) = map { defined $_ ? $self->escape_html($_) : $_ } $link, $target
        if $opts->{escape};
    $target = ( defined $target ) ? " target='$target'" : "";

    return "<a href='$link' $target>$text</a>";

}

=pod

=head2 is_url [text]

Returns true if the text, apart from any space around it, is a URL, and
false if it isn't, including when it only contains one.

=cut

# Shared by every object: is_url only needs the first URL found.
my $_is_url_found;
my $_is_url_finder =
    URI::Find->new( sub { $_is_url_found = $_[1] unless defined $_is_url_found; return $_[1] } );

sub is_url {
    my ( $self, $url ) = @_;
    return 0 unless defined $url;
    ( my $copy = "$url" ) =~ s/^\s+|\s+$//g;
    undef $_is_url_found;
    $_is_url_finder->find( \$copy );
    return ( defined $_is_url_found && $_is_url_found eq $copy ) ? 1 : 0;
}

# Split the inside of some markup into at most 3 parts at unescaped |s,
# then turn \] \[ \| and \\ into ] [ | and \.
sub _split_parts {
    my ($token) = @_;
    return () unless length $token;

    my @parts = ('');
    while ( $token =~ /(\\.|\||[^\\|]+|\\)/gs ) {
        if ( $1 eq '|' && @parts < 3 ) {
            push @parts, '';
        } else {
            $parts[-1] .= $1;
        }
    }
    s/\\([\[\]|\\])/$1/g for @parts;
    return @parts;
}

# A URI::Find that turns each URL into a link with make_link. It holds a
# weak reference, so the object can keep it for a while without a cycle.
sub _url_finder {
    my ( $self, $opts ) = @_;
    my $weak = $self;
    weaken($weak);
    return URI::Find->new(
        sub {
            my ( $uri, $text ) = @_;
            $text = $weak->escape_html($text) if $opts->{escape};
            return $weak->make_link( "$uri", $text, $opts );
        }
    );
}

=head2 escape_html [text]

Returns the text with C<&>, C<< < >>, C<< > >>, C<"> and C<'> replaced by
HTML entities: what the I<escape> option does to text, labels and URLs.
For plugins that want to do the same.

=cut

sub escape_html {
    my ( $self, $text ) = @_;
    return "" unless defined $text;
    my %entity = ( '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;' );
    ( my $escaped = $text ) =~ s/([&<>"'])/$entity{$1}/g;
    return $escaped;
}

my %_formats = map { $_ => 1 } qw(html markdown text);

sub _check_format {
    my ($format) = @_;
    croak "Unknown format '$format': use html, markdown or text"
        if defined $format && !$_formats{$format};
}

# Markdown: backslash the characters that would end or nest a link's text,
# and percent-encode those that would end its URL.
sub _markdown_text {
    ( my $text = shift ) =~ s/([\\\[\]])/\\$1/g;
    return $text;
}

sub _markdown_url {
    my %code = ( '(' => '%28', ')' => '%29', ' ' => '%20' );
    ( my $url = shift ) =~ s/([() ])/$code{$1}/g;
    return $url;
}

# The names the default handlers had before 1.10.
sub _chump_link  { my $self = shift; $self->chump_link(@_) }
sub _chump_image { my $self = shift; $self->chump_image(@_) }
sub _chump_url   { my $self = shift; $self->chump_url(@_) }
sub _make_link   { my $self = shift; $self->make_link(@_) }
sub _is_url      { my $self = shift; $self->is_url(@_) }

# true if a plugin produced something to print: a string, even "0", but not undef or ""
sub _has_output {
    return defined $_[0] && length $_[0];
}

1;

=pod

=head1 BUGS

Not that I know of.

Please report bugs at L<https://github.com/simonwistow/text-chump/issues>.
The source is at L<https://github.com/simonwistow/text-chump>.

=head1 SECURITY

By default Text::Chump doesn't escape anything: whatever is in the text,
including HTML, goes straight into the output, in link text and in the
C<href>, C<src>, C<alt> and C<title> attributes. If the text comes from
someone you don't trust, turn on the I<escape> option:

	my $tc = Text::Chump->new({ escape => 1 });

Handlers you I<install> get the text as it was written, and must escape
it themselves, for example with I<escape_html>.

It is off by default so that code which already escapes the text before
passing it to I<chump>, as earlier versions advised, doesn't escape it
twice. That works too, for example with

	use HTML::Entities qw(encode_entities);
	print $tc->chump(encode_entities($text));

Chump's own markup (C<[>, C<]>, C<|> and C<+>) is left alone by that, and
the C<&> in URLs comes out as C<&amp;>, which is right in HTML.

=head1 COPYING

Copyright 2002-2026 Simon Wistow

Distributed under the same terms as Perl itself.

This software is under no warranty and will probably ruin your life, kill your friends, burn your house and bring about the apocalypse

=head1 AUTHOR

Simon Wistow <simon@thegestalt.org>

=head1 SEE ALSO

L<http://web.archive.org/web/20031205015852/http://usefulinc.com:80/chump/>,
L<Template::Plugin::Chump>, L<Text::WikiFormat>, L<HTML::FromText>,
L<Tie::IxHash>

=cut

