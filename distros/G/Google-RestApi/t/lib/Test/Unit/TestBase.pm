package Test::Unit::TestBase;

# regenerate exchanges by setting the appropriate env vars, e.g:
# TEST_CLASS=Test::Google::RestApi::SheetsApi4 GOOGLE_RESTAPI_CONFIG=~/.google/rest_api.yaml \
# GOOGLE_RESTAPI_LOGGER=t/etc/log4perl.conf prove -v t/run_unit_tests.t

use Test::Unit::Setup;

use Carp qw(confess);
use FindBin;
use Furl::Response;
use Hash::Merge qw(merge);
use HTTP::Status qw(:constants status_message);
use Module::Load qw(load);
use PerlX::Maybe qw(maybe provided);
use Sub::Override;
use Try::Tiny;
use URI ();
use YAML::Any qw(LoadFile);

use parent 'Test::Class';

sub dont_suppress_retries { 0; }
sub dont_create_mock_spreadsheets { 0; }

sub startup : Tests(startup) {
  my $self = shift;

  my $module = ref($self);
  $module =~ s|::|/|g;
  my $exchange_path = "$FindBin::RealBin/unit/$module.pm.exchanges";

  if ($ENV{GOOGLE_RESTAPI_LOGGER} && (my $appender = Log::Log4perl->appender_by_name('UnitTestCapture'))) {
    $appender->file_switch($exchange_path);
    $self->{capture_path} = $exchange_path;
    $self->capture_exchanges;
  } elsif (-s $exchange_path) {
    # -s, not -f: classes that never call the api capture an empty file, and
    # YAML::Syck dies loading one, so empty is treated as missing (rt #176374).
    # normalize the exchanges that we previously collected.
    for (LoadFile($exchange_path)) {
      my $source = delete $_->{source};
      push($self->{exchanges}->{$source}->@*, $_);
    }
  
    $self->_sub_override('Furl', 'request', sub {
      my $test_method = find_test_caller();
      my $exchange = shift $self->{exchanges}->{$test_method}->@*
        or confess "Out of exchanges for $test_method";
      my $response = $exchange->{response};
      my $furl = Furl::Response->new(
        1, $response->{code}, $response->{message}, $response->{headers}, $response->{content},
      );
      return $furl;
    });

    # if we are not capturing exchanges, ensure that we don't send any network
    # traffic during our unit tests. this can happen if we don't have
    # 'Furl::request' overridden with a canned response.
    $self->_sub_override('Furl::HTTP', 'connect',
      sub { confess "For unit testing you need to capture exchanges first"; }
    );

    $self->mock_auth;
    $self->mock_http_no_retries() unless $self->dont_suppress_retries;

    # this allows the tests to check on rest failures without having to wait for retries.
    # sets the right part of retry::backoff to only wait for .1 seconds between retries.
    # otherwise unit tests take ages to run.
    $self->_sub_override('Algorithm::Backoff::Exponential', '_failure', sub { 0.1; });
  } else {
    $self->_sub_override('Furl::HTTP', 'connect',
      sub { confess "For unit testing you need to capture exchanges first"; }
    );
    $self->mock_auth;
    $self->mock_http_no_retries() unless $self->dont_suppress_retries;
  }

  $self->create_mock_spreadsheets() unless $self->dont_create_mock_spreadsheets;

  return;
}

sub shutdown : Tests(shutdown) {
  my $self = shift;
  eval { $self->delete_mock_spreadsheets unless $self->dont_create_mock_spreadsheets; };
  $self->_sub_restore();
  # a class that never called the api captured nothing, so don't leave an
  # empty exchanges file behind to be shipped.
  my $capture_path = delete $self->{capture_path};
  unlink $capture_path if $capture_path && -z $capture_path;
  return;
}

sub create_mock_spreadsheets {
  my $self = shift;
  my @names = @_;
  push @names, mock_spreadsheet_name() unless @names;
  my $sheets_api = mock_sheets_api();
  $self->{mock_spreadsheets}{$_} = $sheets_api->create_spreadsheet(title => $_) for (@names);
  return scalar @names;
}

sub delete_mock_spreadsheets {
  my $self = shift;
  my $sheets_api = mock_sheets_api();
  $sheets_api->delete_spreadsheet($_->spreadsheet_id) for (values $self->{mock_spreadsheets}->%*);
  delete $self->{mock_spreadsheets};
  $sheets_api->delete_all_spreadsheets_by_filters("name contains 'mock_spreadsheet'");
  return;
}

sub mock_auth {
  my $self = shift;
  $self->_sub_override('Google::RestApi::Auth::OAuth2Client', 'headers', sub { []; });
}

sub mock_spreadsheet {
  my $self = shift;
  my $name = shift || mock_spreadsheet_name();
  return $self->{mock_spreadsheets}{$name};
}

sub mock_spreadsheet_id {
  my $self = shift;
  my $name = shift || mock_spreadsheet_name();
  return $self->{mock_spreadsheets}{$name}->spreadsheet_id;
}

sub mock_spreadsheet_uri {
  my $self = shift;
  my $name = shift || mock_spreadsheet_name();
  return $self->{mock_spreadsheets}{$name}->spreadsheet_uri;
}

sub mock_worksheet {
  my $self = shift;
  my $ss = $self->mock_spreadsheet(@_);
  return $ss->open_worksheet(id => 0);
}

sub mock_worksheet_uri {
  my $self = shift;
  my $name = shift || mock_worksheet_name();
  return $self->mock_worksheet->worksheet_uri;
}

sub mock_http_no_retries {
  my $self = shift;
  $self->_sub_override('Google::RestApi', 'max_attempts', sub { 1; });
  return;
}

sub mock_http_response {
  my $self = shift;

  my $p = validate_named(\@_,
    code     => Int|StrMatch[qr/^die$/], { default => HTTP_OK },
    response => Str, { default => '{}' },
    message  => Str, { optional => 1 },
  );

  my $code = $p->{code};
  my $response = $p->{response};
  my $message = $p->{code} eq 'die' ? "Furl died" : status_message($code);

  my $sub = $code eq 'die' ?
    sub { die $message; }
      :
    sub { Furl::Response->new(1, $code, $message, [], $response); };

  $self->_sub_override('Furl', 'request', $sub);
  # this allows the tests to check on rest failures without having to wait for retries.
  # sets the right part of retry::backoff to only wait for .1 seconds between retries.
  # otherwise unit tests take ages to run.
  $self->_sub_override('Algorithm::Backoff::Exponential', '_failure', sub { 0.1; });

  return;
}

sub capture_exchanges {
  my $self = shift;
  load('Google::RestApi');
  my $orig = \&Google::RestApi::_api_callback;

  $self->_sub_override('Google::RestApi', '_api_callback', sub {
    my ($api) = @_;
    $orig->($api);

    my $transaction = $api->transaction();
    my $response    = $transaction->{response} or return;
    my $request     = $transaction->{request} || {};

    my $request_uri = URI->new($request->{uri});
    my %exchange = (
      source  => find_test_caller(),
      request => ($request->{method} || '') . ' ' . $request_uri->path,

      provided $request->{params} && $request->{params}->%*,
      query_params => $request->{params},

      provided $request->{content},
      request_content => $request->{content},

      response => {
        code    => $response->code,
        message => $response->message,
        headers => [$response->headers->flatten],

        maybe
        content => $response->{content},
      }
    );

    get_logger('unit.test.capture')->info(Dump(\%exchange) . "\n");
    return;
  });

  return;
}

sub _sub_override {
  my $self = shift;
  my ($module, $sub, $code) = @_;

  load($module);
  $self->{overrides} //= Sub::Override->new;
  $self->{overrides}->replace("${module}::${sub}" => $code);

  return;
}

# delete the references so the modules get restored.
sub _sub_restore {
  my $self = shift;
  delete $self->{overrides};
  return;
}

1;
