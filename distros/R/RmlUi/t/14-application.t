use strict;
use warnings;
use Test::More;
use RmlUi::Application;
use RmlUi;

ok(RmlUi::Application->can('new'), 'application class available');
ok(!eval { RmlUi::Application->new(width => 0); 1 }, 'invalid options rejected');
ok(!RmlUi::is_initialized(), 'validation leaves runtime unclaimed');
ok(RmlUi::initialize(), 'headless runtime initialized');
ok(!eval { RmlUi::Application->new; 1 }, 'cannot replace existing runtime');
ok(RmlUi::is_initialized(), 'headless runtime preserved');
RmlUi::shutdown();

# Exercise the wrapper independently of an SDL/OpenGL display.
{
    package Local::DocumentContext;
    sub load_document { shift->_load(@_) }
    sub load_document_from_string { shift->_load(@_) }
    sub _load {
        my ($self, @args) = @_;
        $self->{args} = \@args;
        return $self->{result};
    }
}

subtest 'document loading contract without a display' => sub {
    my $document = bless {}, 'Local::Document';
    my $context = bless { result => $document }, 'Local::DocumentContext';
    my $app = bless {}, 'RmlUi::Application';
    no warnings 'redefine';
    local *RmlUi::Application::context = sub { $context };
    for my $method (qw(load_document load_document_from_string)) {
        my @args = $method eq 'load_document' ? ('test.rml') : ('<rml/>', 'test.rml');
        $context->{result} = $document;
        is($app->$method(@args), $document, "$method returns the document");
        is_deeply($context->{args}, \@args, "$method forwards arguments");
        $context->{result} = undef;
        my $ok = eval { $app->$method(@args); 1 };
        ok(!$ok, "$method throws on failure");
        like($@, qr/Cannot load RmlUi document/, "$method reports the load failure");
    }
    done_testing;
};

subtest 'native application lifecycle' => sub {
    plan skip_all => 'set RMLUI_TEST_WINDOW=1 to exercise native applications'
        unless $ENV{RMLUI_TEST_WINDOW};

    my $app = RmlUi::Application->new(title => 'Application test', width => 320, height => 240);
    my $ctx = $app->context;
    ok($ctx->is_valid, 'underlying context is valid');
    my $doc = $app->load_document_from_string('<rml><body><button id="quit">Quit</button></body></rml>');
    ok($doc->is_valid, 'document loaded');
    $doc->show;
    my $button = $doc->get_element_by_id('quit');
    $button->add_event_listener(click => sub { $app->quit });
    ok(!eval { $app->run(-1); 1 }, 'invalid wait rejected');
    ok($ctx->is_valid, 'validation preserves live application');
    {
        # Deterministically simulate a user action on the first poll, while
        # still rendering a real native frame and dispatching a native event.
        no warnings 'redefine';
        my $poll = \&RmlUi::Context::process_events;
        local *RmlUi::Context::process_events = sub {
            my $result = $poll->($_[0], 0);
            $button->dispatch_event('click');
            return $result;
        };
        $app->run;
    }
    ok(!RmlUi::is_initialized(), 'run closes runtime after quit');
    ok(!$ctx->is_valid, 'run invalidates context');
    ok(!$doc->is_valid, 'run invalidates document');
    ok(!eval { $app->run; 1 }, 'closed application cannot run again');

    my $next = RmlUi::Application->new(width => 320, height => 240);
    $app->close;
    ok($next->context->is_valid, 'stale close does not affect new application');
    $next->quit;
    $next->run;
    ok(!RmlUi::is_initialized(), 'quit before run closes application');

    my $bad = RmlUi::Application->new(width => 320, height => 240);
    my $bad_ctx = $bad->context;
    my $exception = bless {}, 'Local::Exception';
    {
        no warnings 'redefine';
        local *RmlUi::Context::update = sub { die $exception };
        ok(!eval { $bad->run; 1 }, 'run propagates frame exception');
        is($@, $exception, 'original exception object preserved');
    }
    ok(!$bad_ctx->is_valid, 'exception shuts down native context');
    ok(!RmlUi::is_initialized(), 'exception releases runtime');

    my $last = RmlUi::Application->new(width => 320, height => 240);
    $last->close;
    $last->close;
    ok(!RmlUi::is_initialized(), 'explicit close is idempotent');
    done_testing;
};

done_testing;
