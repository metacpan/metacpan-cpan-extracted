package Mojolicious::Plugin::WithCSRFProtection;

# ABSTRACT: Mojolicious plugin providing CSRF protection at the routing level

use Mojo::Base 'Mojolicious::Plugin';
use Mojo::Util ();
use Mojolicious::Routes::Match;

our $VERSION = '1.04';

sub register {
    my ( $self, $app ) = @_;

    my $routes = $app->routes;

    $app->helper(
        'reply.bad_csrf' => sub {
            my ($c) = @_;
            $c->res->code(403);
            $c->render_maybe('bad_csrf')
                or $c->render( text => 'Failed CSRF check' );
            return;
        }
    );

    $routes->add_condition(
        with_csrf_protection => sub {
            my ( $route, $c ) = @_;

            # Conditions are checked before Mojolicious skips websocket routes
            # for normal requests, so leave those requests to other routes.
            return if $route->is_websocket && !$c->tx->is_websocket;

            if ( $Mojolicious::VERSION >= 9.48 ) {
                if ( $c->validation->csrf_protect->has_error('csrf_token') ) {
                    return _reject($c);
                }
            }
            else {
                my $csrf = $c->req->headers->header('X-CSRF-Token')
                    || $c->param('csrf_token');

                unless ( $csrf
                    && Mojo::Util::secure_compare( $csrf, $c->csrf_token ) )
                {
                    return _reject($c);
                }
            }

            return 1;
        }
    );

    $routes->add_shortcut(
        with_csrf_protection => sub {
            my ($route) = @_;
            if ( $Mojolicious::VERSION >= 9 ) {
                return $route->requires( with_csrf_protection => 1 );
            }
            else {
                return $route->over( with_csrf_protection => 1 );
            }
        }
    );

    return;
}

sub _reject {
    my ($c) = @_;

    $c->reply->bad_csrf unless $c->stash->{'mojo.finished'};

    # A failed condition only makes Mojolicious try the remaining routes, and
    # one of them may match too. Replace the match object, so that whatever is
    # found from here on is not dispatched to.
    $c->match( Mojolicious::Routes::Match->new( root => $c->app->routes ) );

    return;
}

1;

__END__

=head1 SYNOPSIS

   # in a lite application
   post '/some-url' => ( with_csrf_protection => 1 ) => sub { ... };

   # in a full application
   $app->routes->post('/some-url')
               ->with_csrf_protection
               ->to(...);

=head1 DESCRIPTION

This Mojolicious plugin provides a routing condition (called
C<with_csrf_protection>) and routing shortcut to add that condition (also called
C<with_csrf_protection>) that can be used to protect against cross site request
forgery.

Adding the condition to the route checks a valid CSRF token was passed, either
in the C<X-CSRF-Token> HTTP header or in the C<csrf_token> parameter.

Which token is used depends on the version of Mojolicious. Since 9.48, the
C<csrf_token> parameter takes precedence over the header, so a wrong or empty
parameter fails the check even if the header is valid, and so does passing the
parameter more than once (for example in both the query and the form). With
older versions, the header takes precedence. Always get the token from the
C<csrf_token> helper, not from the session: since 9.48, the helper returns a
masked token, and the raw value in the session is not accepted.

Failing the CSRF check causes a 403 error and the C<bad_csrf> template to be
rendered, or if no such template is found a simple error string to be
output. This behavior is unlike most conditions that can be applied to
Mojolicious routes that normally just cause the route matching to fail and
alternative subsequent routes to be evaluated, but immediately returning an
error response makes sense for a failed CSRF check.  The actual error rendering
is performed by the C<reply.bad_csrf> helper that this plugin installs, and if
you want different error output you should override that helper.

=head1 EXAMPLES

=head2 A Mojolicious::Lite application

Here's a simple Mojolicious application that I can run on my desktop computer
that creates a very simple web interface to adding things to do to my
C<todo.txt>.

Because I don't want anyone web page on the internet to be able to tell my
browser to add whatever that web page feels like to my todo list, I add CSRF
protection with the C<< with_csrf_protection => 1 >> condition to the POST.

  #!/usr/bin/perl

  use Mojolicious::Lite;

  plugin 'WithCSRFProtection';
  plugin 'TagHelpers';

  get '/' => sub {} => 'index';

  post '/note' => (with_csrf_protection => 1) => sub {
      my ($c) = @_;
      open my $fh, '>>', $ENV{HOME}.'/todo.txt' or die "Can't open todo: $!";
      print $fh $c->param('item'), "\n";
  };

  app->start;

  __DATA__
  @@ index.html.ep
  <html>
  <body>
  %= form_for note => begin
      %= text_field 'item'
      %= csrf_field
      %= submit_button
  % end
  </body>
  </html>

  @@ note.html.ep
  <html>
  <body>
  Okay, I wrote that down!
  </body>
  </html>

The template for the index makes use of the C<csrf_field> tag helper to
render a hidden input field containing the current csrf_token:

  <html>
  <body>
  <form action="/note" method="POST">
    <input name="item" type="text">
    <input name="csrf_token" type="hidden" value="428d33ed67f886dd1a2c1a3c493708f5158bf77d">
    <input type="submit" value="Ok">
  </form></body>
  </html>

However if a bad agent causes your browser to try POSTing to the form without
the CSRF token (or for that matter the corresponding session cookie), you just
get the standard CSRF protection error message:

   shell$ curl -X POST -F 'item=transfer money to bad guys' http://127.0.0.1:3000/note
   Failed CSRF check

=head2 A Mojolicious AJAX application

In this example we have a hypothetical Mojolicious application that uses jQuery
to POST some JSON to the server.  To provide CSRF protection we make use of the
C<X-CSRF-Token> header.

It's possible to configure jQuery to add additional headers on each request:

   <script>
      $.ajaxSetup({ headers:
   %  use Mojo::JSON qw( to_json );
   %== to_json({ 'X-CSRF-Token' => $c->csrf_token })
      });
   </script>

Once you've done this it's further possible wherever you define your routes to
require this CSRF header (or one of the C<csrf_token> parameters) with the
C<with_csrf_protection> shortcut (which just applies the C<with_csrf_protection>
condition)

 sub startup {
   my ($self) = @_;
   $self->routes
        ->post('/launch-nukes')
        ->with_csrf_protection
        ->to('nuke#launch');
   ...
 }

=head1 AUTHOR

Mark Fowler <mfowler@maxmind.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2016 by MaxMind, Inc..

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
