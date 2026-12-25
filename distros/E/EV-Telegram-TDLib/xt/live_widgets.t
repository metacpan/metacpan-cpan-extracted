use strict;
use warnings;
use Test::More;

# A bot and a user account talking to each other: an HTML widget and its
# queries, a streamed draft and its Stop button, and an ephemeral answer to a
# button press.

plan skip_all => 'author test: set AUTHOR_TESTING=1' unless $ENV{AUTHOR_TESTING};
for my $v (qw(TD_API_ID TD_API_HASH TD_DATABASE_DIRECTORY TD_BOT_DATABASE_DIRECTORY)) {
    plan skip_all => "set $v to run the live widget test" unless $ENV{$v};
}
my $token = $ENV{TD_BOT_TOKEN};
if (!defined $token && $ENV{TD_BOT_TOKEN_FILE}) {
    open my $fh, '<', $ENV{TD_BOT_TOKEN_FILE} or die "bot token file: $!";
    chomp($token = <$fh>);
}
plan skip_all => 'set TD_BOT_TOKEN or TD_BOT_TOKEN_FILE' unless $token;

use EV;
use EV::Telegram::TDLib;

my $nonce = sprintf '%d_%d', $$, time;
my $user = EV::Telegram::TDLib->new(
    api_id => $ENV{TD_API_ID}, api_hash => $ENV{TD_API_HASH},
    database_directory => $ENV{TD_DATABASE_DIRECTORY}, on_error => sub {},
    on_code     => sub { BAIL_OUT 'user session is not authenticated' },
    on_password => sub { BAIL_OUT 'user session is not authenticated' });
my $bot = EV::Telegram::TDLib->new(
    api_id => $ENV{TD_API_ID}, api_hash => $ENV{TD_API_HASH}, bot_token => $token,
    database_directory => $ENV{TD_BOT_DATABASE_DIRECTORY}, on_error => sub {});

my (%got, $bot_id, $my_id, $done);
sub finish { return if $done++; $bot->close(sub { $user->close(sub { EV::break }) }) }
sub failed { my ($step, $e) = @_; $got{error} = "$step: $e->{code} $e->{message}"; finish() }

# --- step 1: a widget, one query from it, and an edit
$bot->on_message(sub {
    my ($m) = @_;
    return if $m->{is_outgoing} || ($m->{content}{text}{text} // '') !~ /\Q$nonce\E/;
    $my_id = $m->{chat_id};
    $bot->send_widget($my_id, "<b>\x{2713} $nonce</b>", public_data => 'before',
        allow_queries => 1, shared => 1, caption => "caption $nonce", sub {
            my ($sent, $e) = @_;
            # Telegram decides per bot: its own HTTP API gives the same answer
            if ($e && $e->{message} eq 'INPUT_MEDIA_WIDGET_NOT_ALLOWED') {
                $got{widgets_refused} = 1;
                return step_draft();
            }
            return failed('send_widget', $e) if $e;
            $got{sent} = $sent;
        });
});
$user->on_message(sub {
    my ($m) = @_;
    my $c = $m->{content} || {};
    return if $m->{is_outgoing} || ($m->{chat_id} // 0) != ($bot_id // -1);
    if (($c->{'@type'} // '') eq 'messageWidget' && ($c->{html} // '') =~ /\Q$nonce\E/) {
        $got{widget} = $c;
        $user->query_widget($bot_id, $m->{id}, "q\0$nonce", sub {
            my ($a, $e) = @_;
            return failed('query_widget', $e) if $e;
            $got{answer} = $a->{data};
            $bot->edit_widget($my_id, $got{sent}{id}, public_data => 'after', sub {
                my (undef, $e2) = @_;
                return failed('edit_widget', $e2) if $e2;
                step_draft();
            });
        });
    }
    elsif (($c->{text}{text} // '') eq "button $nonce") {
        $user->press($bot_id, $m->{id}, "press $nonce", sub { });
    }
});
$bot->on_widget_query(sub {
    my ($q) = @_;
    $got{query} = $q;
    $bot->answer_widget_query($q->{id}, "a \x{2713} $nonce", sub { });
});

# --- step 2: a streamed draft, stopped by the user
my $draft_id = 1 + int rand 1e9;
sub step_draft {
    $bot->send_draft($my_id, $draft_id, "draft $nonce", can_stop => 1, sub {
        my (undef, $e) = @_;
        return failed('send_draft', $e) if $e;
    });
}
$user->on_update(sub {
    my ($u) = @_;
    my $type = $u->{'@type'} // '';
    if ($type eq 'updatePendingMessage' && $u->{draft_id} eq $draft_id) {
        return if $got{pending}++;
        $got{draft_text} = $u->{content}{text}{text};
        $user->stop_draft($bot_id, $u->{draft_id}, sub {
            my (undef, $e) = @_;
            return failed('stop_draft', $e) if $e;
        });
    }
    elsif ($type eq 'updateMessageContent' && ($u->{new_content}{'@type'} // '') eq 'messageWidget') {
        $got{edited} = $u->{new_content}{public_data};
    }
    elsif ($type eq 'updateMessageEphemeralContent' && $u->{ephemeral_content}) {
        my $text = $u->{ephemeral_content}{content}{text}{text};
        if (!$got{ephemeral_seen}) {
            $got{ephemeral_seen} = $text;
            step_edit_ephemeral();
        }
        elsif (!$got{ephemeral_edited}) {
            $got{ephemeral_edited} = $text;
            $bot->delete_ephemeral($my_id, $my_id,
                                   $got{replied}{ephemeral_message_id}, sub {
                my (undef, $e) = @_;
                return failed('delete_ephemeral', $e) if $e;
                step_counts();
            });
        }
    }
});
$bot->on_draft_stopped(sub {
    $got{stopped} = [@_];
    $bot->send_message($my_id, "button $nonce", reply_markup => $bot->inline_keyboard(
        [[ { text => 'press', data => "press $nonce" } ]]), sub { });
});

# --- step 3: an ephemeral answer to the press
$bot->on_callback_query(sub {
    my ($q) = @_;
    return unless ($q->{data} // '') eq "press $nonce";
    $bot->reply_ephemeral($q->{id}, "only you $nonce", replace => 1, sub {
        my ($m, $e) = @_;
        return failed('reply_ephemeral', $e) if $e;
        $got{replied} = $m;
        step_edit_ephemeral();
    });
});

# by the id the answer came back with, once the user has seen the answer
sub step_edit_ephemeral {
    return unless $got{replied} && $got{ephemeral_seen} && !$got{editing}++;
    my $id = $got{replied}{ephemeral_message_id};
    $bot->edit_ephemeral($my_id, $my_id, $id, "edited $nonce", sub {
        my (undef, $e) = @_;
        return failed('edit_ephemeral', $e) if $e;
    });
}

# --- step 4: several counts at once
sub step_counts {
    $user->message_counts($bot_id, [qw(Photo Url)], sub {
        my ($n, $e) = @_;
        return failed('message_counts', $e) if $e;
        $got{counts} = $n;
        finish();
    });
}

my ($user_up, $bot_up);
sub kick { $user->send_message($bot_id, "/start $nonce", sub { }) if $user_up && $bot_up }
$user->login(sub {
    my (undef, $e) = @_; BAIL_OUT("user login: $e->{message}") if $e;
    $user_up = 1; kick();
});
$bot->login(sub {
    my (undef, $e) = @_; BAIL_OUT("bot login: $e->{message}") if $e;
    $bot->me(sub {
        my ($u, $ue) = @_; BAIL_OUT("me: $ue->{message}") if $ue;
        $bot_id = $u->{id}; $bot_up = 1; kick();
    });
});

my $timeout = EV::timer 60, 0, sub { $got{error} //= 'timed out'; finish() };
EV::run;

is $got{error}, undef, 'every step was accepted';
SKIP: {
    skip 'Telegram does not let this bot send widgets', 7 if $got{widgets_refused};
    is $got{widget}{html}, "<b>\x{2713} $nonce</b>", 'the user received the widget HTML';
    is $got{widget}{caption}{text}, "caption $nonce", 'and its caption';
    like $got{sent}{content}{widget_id}, qr/\A[1-9]\d*\z/, 'a shared widget has an id to send again';
    is $got{query}{data}, "q\0$nonce", 'the bot received the query byte for byte';
    is $got{query}{source}, 'message', 'as a query from a message';
    is $got{answer}, "a \x{2713} $nonce", 'and its answer reached the user';
    is $got{edited}, 'after', 'the user saw the edited data';
}
is $got{draft_text}, "draft $nonce", 'the user saw the streamed draft';
is_deeply $got{stopped}, [$my_id, $draft_id, undef], 'and stopping it reached the bot';
is $got{ephemeral_seen}, "only you $nonce", 'the user saw the ephemeral answer';
is $got{ephemeral_edited}, "edited $nonce", 'and its edit, by the id it came back with';
is_deeply [sort keys %{ $got{counts} || {} }], [qw(Photo Url)], 'both counts came back';

done_testing;
