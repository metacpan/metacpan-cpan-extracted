use strict;
use warnings;
use Test::More;

BEGIN { $ENV{EV_TDLIB_SHUTDOWN_TIMEOUT} = 0.1 }

use EV;
use EV::Telegram::TDLib;
use Cpanel::JSON::XS;

my @sent;
{
    no warnings 'redefine';
    *EV::Telegram::TDLib::_send = sub { push @sent, $_[1] };
}
sub last_req { Cpanel::JSON::XS->new->utf8->decode($sent[-1]) }
sub reply    { my ($c, $json) = @_; my $x = last_req()->{'@extra'};
               $c->inject_raw($json =~ s/\}\z/,"\@extra":"$x"}/r) }
sub refused  { my ($code, $re, $name) = @_; my $n = @sent;
               my $e = do { local $@; eval { $code->(); 1 } ? '' : $@ };
               like $e, $re, $name; is scalar(@sent), $n, "$name: nothing sent" }

my $td = EV::Telegram::TDLib->new(
    api_id => 1, api_hash => 'x', database_directory => 't/tmp-1872');

# --- welcome messages: TDLib sends the list as an update before it answers,
# and sends no update at all once the list has been loaded
{
    my @got;
    $td->welcome_messages(-100, sub { push @got, [@_] });
    is last_req()->{'@type'}, 'loadChatWelcomeMessages', 'welcome_messages loads the list';
    $td->inject_raw('{"@type":"updateChatWelcomeMessages","chat_id":-100,'
                  . '"messages":[{"@type":"welcomeMessage","id":1}]}');
    reply($td, '{"@type":"ok"}');
    is_deeply [map { $_->{id} } @{ $got[0][0] }], [1], 'and answers with it';

    $td->welcome_messages('-100', sub { push @got, [@_] });
    reply($td, '{"@type":"ok"}');
    is_deeply [map { $_->{id} } @{ $got[1][0] }], [1], 'a second call needs no new update';

    $td->inject_raw('{"@type":"updateChatWelcomeMessages","chat_id":-100,"messages":[]}');
    $td->welcome_messages(-100, sub { push @got, [@_] });
    reply($td, '{"@type":"ok"}');
    is_deeply $got[2][0], [], 'an emptied list is empty';

    $td->welcome_messages(-200, sub { push @got, [@_] });
    reply($td, '{"@type":"error","code":400,"message":"Not enough rights"}');
    is $got[3][0], undef, 'an error gives no list';
    is $got[3][1]{code}, 400, 'but the error';

    $td->add_welcome_message(-100, '*hi*', parse_mode => 'markdown', sub {});
    my $r = last_req();
    is $r->{'@type'}, 'addChatWelcomeMessage', 'add_welcome_message sends its method';
    is $r->{input_message_content}{text}{text}, 'hi', 'with formatted text';
    $td->add_welcome_message(-100, { file => 'p.jpg', kind => 'photo' }, sub {});
    is last_req()->{input_message_content}{'@type'}, 'inputMessagePhoto', 'or a file';
    $td->edit_welcome_message(-100, 1, 'new', sub {});
    $r = last_req();
    is $r->{'@type'}, 'editChatWelcomeMessage', 'edit_welcome_message sends its method';
    is $r->{welcome_message_id}, 1, 'for one message';
}

# --- deleting them: TDLib knows only a loaded list. It calls a message of any
# other one not found, and aborts the process on deleteAllChatWelcomeMessages
# when it has none, so that request must never be sent
{
    my $json = Cpanel::JSON::XS->new->utf8;
    my $list = sub { $td->inject_raw($json->encode({
        '@type' => 'updateChatWelcomeMessages', chat_id => $_[0],
        messages => [ map { { '@type' => 'welcomeMessage', id => $_ } } @{ $_[1] } ] })) };
    my $since = 0;
    my $new = sub { my @r = map { $json->decode($_) } @sent[ $since .. $#sent ];
                    $since = @sent; @r };
    my $answer = sub { my ($req, $r) = @_;
        $td->inject_raw($json->encode({ %$r, '@extra' => $req->{'@extra'} })) };
    my $ok   = { '@type' => 'ok' };
    my $gone = { '@type' => 'error', code => 400, message => 'Message not found' };
    my @got;
    my $done = sub { push @got, [@_] };

    $new->();
    $td->delete_welcome_message(-300, 1, $done);
    my @r = $new->();
    is_deeply [map { $_->{'@type'} } @r], ['loadChatWelcomeMessages'],
        'delete_welcome_message loads the list first';
    $list->(-300, [1, 2]);
    $answer->($r[0], $ok);
    @r = $new->();
    is_deeply [map { ($_->{'@type'}, $_->{welcome_message_id}) } @r],
        ['deleteChatWelcomeMessage', 1], 'and then deletes the message';
    # a refresh TDLib had in flight brings the message back before the ok
    $list->(-300, [1, 2]);
    $answer->($r[0], $ok);
    is $got[0][0]{'@type'}, 'ok', 'and reports it';
    $td->welcome_messages(-300, sub { push @got, [@_] });
    $answer->($new->(), $ok);
    is_deeply [map { $_->{id} } @{ $got[1][0] }], [2],
        'a late refresh does not bring a deleted message back';

    @got = ();
    $td->delete_all_welcome_messages(-300, $done);
    $answer->($new->(), $ok);
    is_deeply [map { ($_->{'@type'}, $_->{welcome_message_id}) } @r = $new->()],
        ['deleteChatWelcomeMessage', 2], 'delete_all_welcome_messages deletes what is left';
    $answer->($r[0], $ok);
    is $got[0][0]{'@type'}, 'ok', 'and reports it';

    @got = ();
    $td->delete_all_welcome_messages(-300, $done);
    $answer->($new->(), $ok);
    is_deeply [$new->()], [], 'with none left it sends nothing more';
    is $got[0][0]{'@type'}, 'ok', 'and still succeeds';

    @got = ();
    $list->(-300, [4, 5, 6]);
    $td->delete_all_welcome_messages(-300, $done);
    $answer->($new->(), $ok);
    @r = $new->();
    is scalar(@r), 3, 'several are deleted one by one';
    $answer->($r[0], $ok);
    $answer->($r[1], $gone);
    is scalar(@got), 0, 'it waits for all of them';
    $answer->($r[2], $ok);
    is $got[0][0]{'@type'}, 'ok', 'one that is already gone is no failure';
    is scalar(@got), 1, 'and it calls back once';

    @got = ();
    $list->(-300, [7, 8]);
    $td->delete_all_welcome_messages(-300, $done);
    $answer->($new->(), $ok);
    @r = $new->();
    $answer->($r[0], { '@type' => 'error', code => 403, message => 'NO_RIGHTS' });
    $answer->($r[1], $ok);
    is_deeply [$got[0][0], $got[0][1]{code}], [undef, 403], 'any other failure is reported';

    @got = ();
    $td->delete_all_welcome_messages(-400, $done);
    $answer->($new->(), { '@type' => 'error', code => 400, message => 'Not enough rights' });
    is_deeply [$got[0][0], $got[0][1]{code}], [undef, 400], 'so is a failure to load';
    is_deeply [$new->()], [], 'with nothing sent after it';
}

# --- the spam mark
{
    $td->inject_raw('{"@type":"updateNewChat","chat":{"@type":"chat","id":7,'
                  . '"is_marked_as_spam":false,"has_welcome_messages":false}}');
    $td->inject_raw('{"@type":"updateChatIsMarkedAsSpam","chat_id":7,"is_marked_as_spam":true}');
    ok $td->chat(7)->{is_marked_as_spam}, 'the cached chat follows the spam mark';
    $td->inject_raw('{"@type":"updateChatHasWelcomeMessages","chat_id":7,"has_welcome_messages":true}');
    ok $td->chat(7)->{has_welcome_messages}, 'and has_welcome_messages';
    $td->mark_not_spam(7, sub {});
    is last_req()->{'@type'}, 'markChatAsNotSpam', 'mark_not_spam sends its method';
    is last_req()->{chat_id}, 7, 'for the chat';
}

# --- several counts in one request
{
    my @got;
    $td->message_counts(-100, [qw(Photo Video searchMessagesFilterUrl)],
        topic => 3, local => 1, sub { push @got, [@_] });
    my $r = last_req();
    is $r->{'@type'}, 'getChatMessageCounts', 'message_counts sends its method';
    is_deeply [map { $_->{'@type'} } @{ $r->{filters} }],
        [map { "searchMessagesFilter$_" } qw(Photo Video Url)], 'with every filter, in order';
    is $r->{topic_id}{forum_topic_id}, 3, 'topic';
    ok $r->{return_local}, 'local';
    reply($td, '{"@type":"chatMessageCounts","counts":[5,-1,7]}');
    is_deeply $got[0][0], { Photo => 5, Video => -1, searchMessagesFilterUrl => 7 },
        'the counts come back under the names given';
    $td->message_counts(-100, ['Photo'], sub { push @got, [@_] });
    reply($td, '{"@type":"error","code":400,"message":"x"}');
    is $got[1][1]{code}, 400, 'an error is passed on';
    refused sub { $td->message_counts(-100, [], sub {}) }, qr/at least one filter/, 'no filters';
    refused sub { $td->message_counts(-100, 'Photo', sub {}) }, qr/arrayref/, 'a bare filter';
    refused sub { $td->message_counts(-100, ['Phoot'], sub {}) }, qr/unknown message filter/,
        'a mistyped filter';
}

# --- bot settings as a plain hash
{
    $td->set_bot_settings(9, { is_inline => 1, can_join_groups => 0,
        inline_query_placeholder => 'Search', inline_feedback => 100,
        callback_query_mode => 'inline' }, sub {});
    my $r = last_req();
    is $r->{'@type'}, 'setBotSettings', 'set_bot_settings sends its method';
    is $r->{bot_user_id}, 9, 'for the bot';
    my %s = map { $_->{'@type'} => $_ } @{ $r->{settings} };
    is scalar(@{ $r->{settings} }), 5, 'one setting for each key given';
    ok $s{botSettingIsInline}{is_inline}, 'a true flag';
    ok exists $s{botSettingCanJoinGroups}{can_join_groups}
        && !$s{botSettingCanJoinGroups}{can_join_groups}, 'a false flag is sent as false';
    is $s{botSettingInlineQueryPlaceholder}{placeholder}, 'Search', 'a string';
    is $s{botSettingInlineFeedback}{share_denominator}, 100, 'a number';
    is $s{botSettingCallbackQueryMode}{mode}{'@type'}, 'botCallbackQueryModeInline', 'a mode';
    refused sub { $td->set_bot_settings(9, { inline => 1 }, sub {}) },
        qr/unknown bot setting\(s\): inline/, 'a mistyped setting';
    refused sub { $td->set_bot_settings(9, {}, sub {}) }, qr/needs at least one setting/,
        'no settings';
    refused sub { $td->set_bot_settings(9, { callback_query_mode => 'x' }, sub {}) },
        qr/unknown callback query mode/, 'a mistyped mode';

    my @known = sort grep { /\AbotSetting\w/ } keys %EV::Telegram::TDLib::Schema::CLASS_BASE;
    my @keys  = map { my $k = $_; $k =~ s/\AbotSetting//; $k =~ s/(?<!\A)([A-Z])/_$1/g; lc $k } @known;
    is scalar(@keys), 15, 'the catalogue lists the bot settings';
    my %val = (callback_query_mode => 'auto', inline_feedback => 1);
    $td->set_bot_settings(9, { map { $_ => $val{$_} // 1 } @keys }, sub {});
    is_deeply [sort map { $_->{'@type'} } @{ last_req()->{settings} }], \@known,
        'and every one of them can be set';
}

# --- the second username, and inviting users
{
    $td->add_bot_username(9, 'second_bot', sub {});
    is last_req()->{'@type'}, 'addBotSecondaryUsername', 'add_bot_username sends its method';
    is last_req()->{username}, 'second_bot', 'with the name';
    $td->delete_bot_username(9, sub {});
    is last_req()->{'@type'}, 'deleteBotSecondaryUsername', 'delete_bot_username sends its method';
    $td->check_bot_username('x_bot', secondary => 1, sub {});
    ok last_req()->{is_secondary}, 'check_bot_username can check a second username';
    $td->check_bot_username('x_bot', sub {});
    ok !last_req()->{is_secondary}, 'and checks a first one by default';
    $td->invite_users_to_bot(9, [1, 2], sub {});
    is last_req()->{'@type'}, 'inviteUsersToBot', 'invite_users_to_bot sends its method';
    is_deeply last_req()->{user_ids}, [1, 2], 'with the users';
}

# --- options on methods that already existed
{
    $td->post_story(-100, 'p.jpg', music => 'm.mp3', sub {});
    is last_req()->{music}{audio}{path}, 'm.mp3', 'post_story takes music as a path';
    $td->post_story(-100, 'p.jpg',
        music => { file => 'm.mp3', title => 't', performer => 'p', duration => 30 }, sub {});
    is_deeply [@{ last_req()->{music} }{qw(@type title performer duration)}],
        ['inputAudio', 't', 'p', 30], 'or a hashref with its details';
    $td->post_story(-100, 'p.jpg', sub {});
    ok !exists last_req()->{music}, 'and none by default';
    refused sub { $td->post_story(-100, 'p.jpg', music => { title => 't' }, sub {}) },
        qr/music needs a file/, 'music without a file';

    $td->edit_story_music(-100, 5, 'm.mp3', sub {});
    my $r = last_req();
    is $r->{'@type'}, 'editStoryMusic', 'edit_story_music sends its method';
    is $r->{music}{audio}{path}, 'm.mp3', 'with the new music';
    $td->edit_story_music(-100, 5, undef, sub {});
    is last_req()->{music}, undef, 'undef removes it';
    refused sub { $td->edit_story_music(-100, 5, sub {}) }, qr/pass undef to remove/,
        'a forgotten argument does not remove the music';

    $td->topics(-100, custom_emoji_id => '9007199254740993', exclude_open => 1, sub {});
    $r = last_req();
    like $sent[-1], qr/"icon_custom_emoji_id":"9007199254740993"/, 'topics filters by icon';
    ok $r->{exclude_open} && !$r->{exclude_closed}, 'and by state';

    $td->my_link(free_messages => 1, permanent => 1, revoke => 1, sub {});
    $r = last_req();
    ok $r->{$_}, "my_link sets $_"
        for qw(remove_messages_fee return_permanent_link revoke_previous_links);
    refused sub { $td->my_link(permanent => 1, sub {}) }, qr/only with free_messages/,
        'an option TDLib would ignore';

    $td->make_forum(1234, 1, sidebar => 1, sub {});
    ok last_req()->{has_forum_sidebar}, 'make_forum takes sidebar';
    refused sub { $td->make_forum(1234, 1, sidebar => 1, tabs => 1, sub {}) },
        qr/tabs or sidebar, not both/, 'two layouts at once';
}

done_testing;
