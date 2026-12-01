package App::BatchRelease::MetaCPAN 0.001;

# ABSTRACT: Ask MetaCPAN which versions of a distribution it has

use 5.040;
use warnings FATAL => 'all';
use re '/aasx';
use Mojo::Base -base, -signatures;

use Mojo::URL       ();
use Mojo::UserAgent ();
use Mojo::Util      ();
use Sub::Retry      qw{retry};


has api => 'https://fastapi.metacpan.org/v1';


has timeout => 30;


has ua => sub ($self) {
    my $ua = Mojo::UserAgent->new( max_redirects => 3 );
    $ua->connect_timeout(10)->request_timeout( $self->timeout )->inactivity_timeout( $self->timeout );
    return $ua;
};


has attempts => 2;


has retry_delay => 1;


sub get ( $self, $path ) {
    my $url = Mojo::URL->new( $self->api . $path );
    my $tx;
    retry $self->attempts, $self->retry_delay, sub { $tx = $self->ua->get($url) }, sub { !$tx->res->code };
    my $res = $tx->res;
    die "MetaCPAN GET $url: no response: " . ( $tx->error->{message} // 'unknown' ) . "\n" if !$res->code;
    if ( $res->code >= 400 ) {
        my $message = eval { $res->json->{message} } // $res->body;
        die sprintf( "MetaCPAN GET %s: %d %s\n", $url->path, $res->code, $message // q{} );
    }
    return $res->json;
}


has releases_of => sub { {} };


sub releases ( $self, $dist ) {
    return $self->releases_of->{$dist} //= $self->get( '/release/versions/' . Mojo::Util::url_escape($dist) )->{releases} // [];
}


sub versions ( $self, $dist ) {
    return [ map { $_->{version} } @{ $self->releases($dist) } ];
}


sub latest_author ( $self, $dist ) {
    my ($newest) = @{ $self->releases($dist) };
    return $newest ? $newest->{author} : undef;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::BatchRelease::MetaCPAN - Ask MetaCPAN which versions of a distribution it has

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use 5.040;
    use App::BatchRelease::MetaCPAN;

    my $cpan     = App::BatchRelease::MetaCPAN->new( timeout => 30 );
    my $released = grep { $_ eq '0.006' } @{ $cpan->versions('App-BatchRelease') };

=head1 DESCRIPTION

A blocking client of the MetaCPAN API, which needs no token, over
L<Mojo::UserAgent>.  L<App::BatchRelease::State/release_state> takes any
object with a L</versions> method, so a caller that has its own client, such
as App::Clod, passes that one.  Each error message ends in a newline, so C<perl>
adds no file and line to it, and it can be shown as it is.

=head1 ATTRIBUTES

=head2 api

The API base URL.

=head2 timeout

Seconds for each request.

=head2 ua

The L<Mojo::UserAgent>.

=head2 attempts

How many times L</get> sends a request that gets no answer.

=head2 retry_delay

Seconds between two of those L</attempts>.

=head2 releases_of

The answers of L</releases>, by distribution.  Each object asks MetaCPAN once
for a distribution, and keeps the answer for its life.

=head1 METHODS

=head2 get

C<($path)>.

Returns a HashRef, the decoded JSON of the answer.

    my $release = $cpan->get('/release/Foo-Bar');

When no answer comes, such as
after a connect timeout, it sends the request again, up to L</attempts> in
all, and then dies with "no response" and the transport error.  For an answer
of 400 or more it does not send again, and dies with the status and the
message.

=head2 releases

C<($dist)>.

Returns an ArrayRef[HashRef], each release of the distribution, newest first,
as MetaCPAN gives it: a hash reference with C<version>, C<author>, C<status>
and more.  That includes a release that was deleted from CPAN and is on
BackPAN only.  A distribution that MetaCPAN does not know has none.  It asks
once for each distribution, as L</releases_of> says, and an error is not kept.

    my $releases = $cpan->releases('Foo-Bar');

=head2 versions

C<($dist)>.

Returns an ArrayRef[Str], the version of each of L</releases>, newest first.
It counts a release that is on BackPAN only, because PAUSE never takes that
version of the distribution again.

    my $versions = $cpan->versions('Foo-Bar');

=head2 latest_author

C<($dist)>.

Returns a string or undef: the PAUSE ID that uploaded the newest of
L</releases>, or undef when the distribution has no release.

    my $author = $cpan->latest_author('Foo-Bar');

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::BatchRelease|App::BatchRelease>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/App-BatchRelease/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
