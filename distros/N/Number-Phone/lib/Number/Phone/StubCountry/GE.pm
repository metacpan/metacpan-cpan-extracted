# automatically generated file, don't edit



# Copyright 2026 David Cantrell, derived from data from libphonenumber
# http://code.google.com/p/libphonenumber/
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
package Number::Phone::StubCountry::GE;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201219;

my $formatters = [
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '70',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{3})(\\d{3})'
                },
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '32',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{2})(\\d{3})(\\d{2})(\\d{2})'
                },
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '[57]',
                  'pattern' => '(\\d{3})(\\d{2})(\\d{2})(\\d{2})'
                },
                {
                  'format' => '$1 $2 $3 $4',
                  'leading_digits' => '[348]',
                  'national_rule' => '0$1',
                  'pattern' => '(\\d{3})(\\d{2})(\\d{2})(\\d{2})'
                }
              ];

my $validators = {
                'fixed_line' => '
          (?:
            3(?:
              [256]\\d|
              4[124-9]|
              7[0-4]
            )|
            4(?:
              1\\d|
              2[2-7]|
              3[1-79]|
              4[2-8]|
              7[239]|
              9[1-7]
            )
          )\\d{6}
        ',
                'geographic' => '
          (?:
            3(?:
              [256]\\d|
              4[124-9]|
              7[0-4]
            )|
            4(?:
              1\\d|
              2[2-7]|
              3[1-79]|
              4[2-8]|
              7[239]|
              9[1-7]
            )
          )\\d{6}
        ',
                'mobile' => '
          5(?:
            (?:
              (?:
                0555|
                1(?:
                  [17]77|
                  555
                )
              )[5-9]|
              757(?:
                7[7-9]|
                8[01]
              )
            )\\d|
            22252[0-4]
          )\\d\\d|
          5(?:
            0(?:
              0(?:
                1[09]|
                70
              )|
              505
            )|
            1(?:
              0[01]0|
              1(?:
                07|
                33|
                51
              )
            )|
            2(?:
              0[02]0|
              2[25]2
            )|
            3(?:
              0[03]0|
              3[35]3
            )|
            4(?:
              0[04]0|
              411
            )|
            5222|
            9000
          )[0-4]\\d{3}|
          (?:
            5(?:
              0(?:
                0(?:
                  0\\d|
                  1[125-8]|
                  2[02]|
                  3[0-6]|
                  4[04]|
                  5[05]|
                  77|
                  8[0-58]|
                  9[09]
                )|
                (?:
                  [14]\\d|
                  77
                )\\d|
                22[02]|
                888
              )|
              1(?:
                1(?:
                  [03][01]|
                  [124]\\d|
                  5[02-6]|
                  7[0-6]
                )|
                4\\d\\d
              )|
              2(?:
                228|
                555
              )|
              3555|
              4(?:
                4(?:
                  [02-9]\\d|
                  14
                )|
                555
              )|
              5(?:
                [0157-9]\\d\\d|
                200|
                333|
                4(?:
                  44|
                  55
                )
              )|
              6[89]\\d\\d|
              7(?:
                (?:
                  [0147-9]\\d|
                  22
                )\\d|
                5(?:
                  00|
                  [57]5
                )
              )|
              8(?:
                0(?:
                  [018]\\d|
                  2[0-4]
                )|
                5(?:
                  55|
                  8[89]
                )|
                8(?:
                  55|
                  88
                )
              )|
              9(?:
                090|
                [1-35-9]\\d\\d
              )
            )|
            790\\d\\d
          )\\d{4}
        ',
                'pager' => '',
                'personal_number' => '',
                'specialrate' => '',
                'toll_free' => '800\\d{6}',
                'voip' => '70[67]\\d{6}'
              };
my %areanames = ();
$areanames{en} = {"995427", "Xelvachauri",
"995347", "Djava",
"995410", "Mestia",
"995446", "Tkvarcheli",
"995367", "Bordjomi",
"995479", "Chiatura",
"995413", "Senaki",
"995373", "Mtskheta",
"995472", "Tsageri",
"995370", "Gori",
"995496", "Ozurgeti",
"995433", "Kharagauli",
"995353", "Gurdjaani",
"995350", "Telavi",
"995436", "Tskaltubo",
"995349", "Akhmeta",
"995493", "Poti",
"995345", "Stefanstminda\/Kazbegi",
"995425", "Qeda",
"995368", "Khashuri",
"995344", "Tskhinvali",
"99532", "Tbilisi",
"995424", "Shuaxevi",
"995341", "Rustavi",
"995361", "Ninotsminda",
"995364", "Aspindza",
"995348", "Tianeti",
"995356", "DedoplisTskaro",
"995369", "Kareli",
"995365", "Akhaltsikhe",
"995362", "Akhalkalaki",
"995416", "Tsalendjikha",
"995422", "Batumi",
"995342", "Akhalgori",
"995443", "Gagra",
"995494", "lanchxuti",
"995442", "Sukhumi",
"995491", "Terdjola",
"995495", "Khoni",
"995423", "Xulo",
"995417", "Chkhorotskhu",
"995363", "Tsalka",
"995360", "Dmanisi",
"995437", "Lentekhi",
"995448", "Gulripshi",
"995445", "Ochamchire",
"995357", "Marneuli",
"995444", "Gudauta",
"995492", "Zestafoni",
"995352", "Kvareli",
"995418", "Martvili",
"995497", "Tkibuli",
"995432", "Vani",
"995473", "Oni",
"995419", "Choxatauri",
"995415", "Zugdidi",
"995411", "Samtredia",
"995414", "Xobi",
"995372", "Gardabani",
"995374", "Tigvi",
"995412", "Abasha",
"995426", "Kobuleti",
"995439", "Ambrolauri",
"995346", "Dusheti",
"995371", "Kaspi",
"995435", "Sachkhere",
"995358", "Bolnisi",
"995431", "Kutaisi",
"995434", "Bagdati",
"995351", "Sagaredjo",
"995447", "Gali",
"995354", "Lagodekhi",
"995366", "Adigeni",
"995355", "Signagi",
"995359", "TetriTskaro",};
my $timezones = {
               '' => [
                       'Asia/Tbilisi'
                     ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+995|\D)//g;
      my $self = bless({ country_code => '995', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
      return $self if ($self->is_valid());
      $number =~ s/^(?:0)//;
      $self = bless({ country_code => '995', number => $number, formatters => $formatters, validators => $validators, areanames => \%areanames}, $class);
      return $self->is_valid() ? $self : undef;
    }
1;