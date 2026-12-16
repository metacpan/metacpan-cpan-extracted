# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET POST/;
use Plack::Test;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run table_counts/;

# Run deletes and email changes write all their rows or none.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'web_actions');
    my $orm    = $config->orm;
    my $dbh    = $config->connect;

    require Test2::Harness::UI;
    require Test2::Harness::UI::ORM::Table::User;

    my $alice = $orm->insert(users => {username => 'alice', Test2::Harness::UI::ORM::Table::User->password_fields('secret')});
    my $uid   = $alice->field('user_id');

    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);
    my $cookie;
    my $req = sub {
        my ($req) = @_;
        $req->header(Cookie => "id=$cookie") if $cookie;
        my $res = $test->request($req);
        $cookie = $1 if ($res->header('Set-Cookie') // '') =~ m/\bid=([^;]+)/;
        return $res;
    };

    like($req->(POST('/user', [action => 'login', username => 'alice', password => 'secret']))->decoded_content, qr/You have been logged in/, "logged in");

    subtest run_delete => sub {
        my $run = add_run($orm)->{run_id};
        my $log = $orm->insert(log_files => {name => 'log.jsonl.bz2', data => 'log'})->field('log_file_id');
        $orm->handle('runs')->where({run_id => $run})->update({log_file_id => $log});

        my $before = table_counts($orm);

        {
            my $fail = fail_delete('log_files');
            my $res;
            my $warnings = warnings { $res = $req->(GET("/run/$run/delete")) };
            is($res->code, 500, "The delete fails at the last step");
            like($warnings, [qr/boom/], "and says why in the server log");
        }
        is(table_counts($orm),                                      $before, "Every row of the run is still there");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM log_files'), 1,       "and its log file");

        is($req->(GET("/run/$run/delete"))->code,                   200,                               "The run is deleted");
        is(table_counts($orm),                                      {map { ($_ => 0) } keys %$before}, "with every row");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM log_files'), 0,                                 "and its log file");
    };

    my $email = sub {
        my ($local, %params) = @_;
        my $id   = $orm->insert(email => {user_id => $uid, local => $local, domain => 'example.com', verified => 0})->field('email_id');
        my $code = $params{code} ? $orm->insert(email_verification_codes => {email_id => $id})->field('evcode_id') : undef;
        return ($id, $code);
    };
    my $verified = sub { $dbh->selectrow_array('SELECT COUNT(*) FROM email WHERE verified AND local = ?', undef, $_[0]) };
    my $codes    = sub { $dbh->selectrow_array('SELECT COUNT(*) FROM email_verification_codes') };

    subtest email_verify => sub {
        my (undef, $code) = $email->('verify', code => 1);

        {
            my $fail = fail_delete('email_verification_codes');
            my $res;
            my $warnings = warnings { $res = $req->(GET("/user?action=verify&verification_code=$code")) };
            is($res->code, 500, "The code cannot be deleted");
            like($warnings, [qr/boom/], "and the server log says why");
        }
        is($verified->('verify'), 0, "The email is not verified");
        is($codes->(),            1, "The code is kept");

        like($req->(GET("/user?action=verify&verification_code=$code"))->decoded_content, qr/Email address verified/, "verified");
        is($verified->('verify'), 1, "The email is verified");
        is($codes->(),            0, "The code is gone");
    };

    subtest email_delete => sub {
        my ($primary) = $email->('primary');
        $orm->insert(primary_email => {user_id => $uid, email_id => $primary});
        my ($other) = $email->('other', code => 1);

        my $res = $req->(POST('/user', [action => 'Delete', email_id => $primary]));
        like($res->decoded_content, qr/Make another email primary first/, "The primary email cannot be deleted");
        ok($orm->handle('email')->where({email_id => $primary})->count, "It is still there");

        $res = $req->(POST('/user', [action => 'Delete', email_id => $other]));
        like($res->decoded_content, qr/Email address deleted/, "An email with a pending code is deleted");
        is($orm->handle('email')->where({email_id => $other})->count, 0, "It is gone");
        is($codes->(),                                                0, "with its code");
    };
};

done_testing;

# Makes deletes from $table die until the returned guard goes away.
sub fail_delete {
    my ($table) = @_;
    return mock 'DBIx::QuickORM::Handle' => (
        around => [
            delete => sub {
                my ($orig, $self, @args) = @_;
                die "boom\n" if $self->source->table eq $table;
                return $self->$orig(@args);
            },
        ],
    );
}
