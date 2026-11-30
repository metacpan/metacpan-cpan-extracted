use strict;
use warnings;
use utf8;
use Test::More;
use Scalar::Util qw(weaken);
use RmlUi;

{
    package Local::System;
    sub new { bless { now => 10, clipboard => '', logs => [], translations => [], paths => [] }, shift }
    sub get_elapsed_time {
        my ($self) = @_;
        die "clock failure\n" if $self->{fail_clock};
        $self->{reenter}->() if $self->{reenter};
        return $self->{now};
    }
    sub set_clipboard_text { $_[0]{clipboard} = $_[1] }
    sub get_clipboard_text { $_[0]{clipboard} }
    sub log_message {
        my ($self, @args) = @_;
        push @{$self->{logs}}, \@args;
        die "log failure\n" if $self->{fail_log};
        return 0; # should never request a debugger break
    }
    sub translate_string {
        my ($self, $input) = @_;
        push @{$self->{translations}}, $input;
        return $input eq 'Original' ? 'Translated' : undef;
    }
    sub join_path {
        my ($self, @args) = @_;
        push @{$self->{paths}}, \@args;
        return undef;
    }
}

ok(!eval { RmlUi::initialize(system => {}); 1 }, 'system must be an object');
ok(!eval { RmlUi::initialize(bogus => 1); 1 }, 'unknown option rejected');
my $system = Local::System->new;
my $weak = $system;
weaken($weak);
ok(RmlUi::initialize(system => $system), 'custom system installed');
ok(RmlUi::initialize(), 'idempotent initialize');
ok(!eval { RmlUi::initialize(system => $system); 1 }, 'cannot replace live system');
{
    # The binding must not rely on POSIX::isfinite, absent on older Perls.
    no warnings qw(redefine once);
    local *POSIX::isfinite = sub { die "Unexpected POSIX::isfinite call" };
    is(RmlUi::elapsed_time(), 10, 'custom native clock without POSIX isfinite');
}
for my $case (
    [undef, 'undefined'], [[], 'reference'], ['not numeric', 'nonnumeric'],
    [-1, 'negative'], ['Inf', 'infinity'], ['-Inf', 'negative infinity'],
    ['NaN', 'NaN'],
) {
    $system->{now} = $case->[0];
    my $ok = eval { RmlUi::elapsed_time(); 1 };
    ok(!$ok, "$case->[1] clock value rejected");
    like($@, qr/get_elapsed_time must return finite nonnegative seconds/,
        "$case->[1] validation error");
}
$system->{now} = 10;
is(RmlUi::elapsed_time(), 10, 'clock recovers after invalid values');
$system->{now} = 12.5;
is(RmlUi::elapsed_time(), 12.5, 'fractional elapsed time');
$system->{now} = 11;
is(RmlUi::elapsed_time(), 12.5, 'backwards time clamped');
$system->{now} = 13;
RmlUi::set_clipboard_text('café');
is($system->{clipboard}, 'café', 'native set clipboard invokes backend');
is(RmlUi::get_clipboard_text(), 'café', 'native get clipboard preserves Unicode');

my $ctx = RmlUi::create_context('system', 200, 100);
my $doc = $ctx->load_document_from_string(
    '<rml><body><div id="label">Original</div><img src="test.png"/></body></rml>',
    'ui/test.rml');
my $label = $doc->get_element_by_id('label');
like($label->get_inner_rml, qr/Translated/, 'native XML text translated');
ok(@{$system->{translations}}, 'translation callback invoked');
$doc->show;
$ctx->update;
$ctx->render;
ok(@{$system->{paths}}, 'native image path callback invoked');

my $before = scalar @{$system->{logs}};
ok(!$label->set_property('not-a-property', 'bad'), 'invalid CSS logs warning');
ok(@{$system->{logs}} > $before, 'native logging callback invoked');
like($system->{logs}[-1][1], qr/not-a-property/, 'log message delivered');
$system->{fail_log} = 1;
ok(!eval { $label->set_property('not-a-property', 'bad'); 1 }, 'log exception rethrown');
is($@, "log failure\n", 'log exception preserved');
$system->{fail_log} = 0;
$system->{fail_clock} = 1;
ok(!eval { RmlUi::elapsed_time(); 1 }, 'clock exception rethrown');
is($@, "clock failure\n", 'clock exception preserved');
$system->{fail_clock} = 0;
$system->{reenter} = sub { RmlUi::shutdown() };
ok(!eval { RmlUi::elapsed_time(); 1 }, 'system callback reentry rejected');
like($@, qr/host callback|system callback/, 'reentry error');
delete $system->{reenter};
ok($ctx->is_valid, 'runtime survives callback errors');

undef $system;
ok(defined $weak, 'runtime retains system object');
RmlUi::shutdown();
ok(!defined $weak, 'shutdown releases system object');

ok(RmlUi::initialize(system => bless({}, 'Local::Defaults')), 'all methods optional');
RmlUi::set_clipboard_text('native default');
is(RmlUi::get_clipboard_text(), 'native default', 'missing methods fall back');
ok(RmlUi::elapsed_time() >= 0, 'native default clock');
RmlUi::shutdown();
ok(RmlUi::initialize(), 'default system reinitialization');
RmlUi::shutdown();
done_testing;
