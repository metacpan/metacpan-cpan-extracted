package Test::Google::RestApi::SheetsApi4::Range::All;

use Test::Unit::Setup;

use aliased 'Google::RestApi::SheetsApi4::Range::All';

use parent qw(Test::Class Test::Google::RestApi::SheetsApi4::Range::Base);

init_logger;

my $sheet = "'Sheet1'";

sub _constructor : Tests(4) {
  my $self = shift;

  my $ws0 = $self->mock_worksheet;
  my $all = $ws0->range_all();
  isa_ok $all, All, 'range_all';
  is $all->range(), $sheet, 'range is the quoted worksheet name';
  is $all->dimension(), 'ROWS', 'dimension defaults to rows';
  is $ws0->range_all(dim => 'col')->dimension(), 'COLUMNS', 'dimension can be columns';

  return;
}

sub values : Tests(3) {
  my $self = shift;

  my $ws0 = $self->mock_worksheet;
  $ws0->range('A1:B2')->values(values => [[1, 2], [3, 4]]);

  is_deeply $ws0->range_all()->values(), [[1, 2], [3, 4]], 'reads the whole worksheet';
  is_deeply $ws0->range_all(dim => 'col')->values(), [[1, 3], [2, 4]], 'reads the whole worksheet by columns';

  $ws0->range_all()->values(values => [[5, 6], [7, 8]]);
  is_deeply $ws0->range('A1:B2')->values(), [[5, 6], [7, 8]], 'writes from the top left of the worksheet';

  return;
}

1;
