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
package Number::Phone::StubCountry::BW;
use base qw(Number::Phone::StubCountry);

use strict;
use warnings;
use utf8;
our $VERSION = 1.20261210201219;

my $formatters = [
                {
                  'format' => '$1 $2',
                  'leading_digits' => '90',
                  'pattern' => '(\\d{2})(\\d{5})'
                },
                {
                  'format' => '$1 $2',
                  'leading_digits' => '[2-6]',
                  'pattern' => '(\\d{3})(\\d{4})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '7',
                  'pattern' => '(\\d{2})(\\d{3})(\\d{3})'
                },
                {
                  'format' => '$1 $2 $3',
                  'pattern' => '(\\d{4})(\\d{3})(\\d{3})'
                },
                {
                  'format' => '$1 $2 $3',
                  'leading_digits' => '8',
                  'pattern' => '(\\d{3})(\\d{4})(\\d{3})'
                }
              ];

my $validators = {
                'fixed_line' => '
          (?:
            2(?:
              1[01]|
              31|
              [469]\\d|
              5[0-2]|
              7[5-7]|
              89
            )|
            3(?:
              [15-79]\\d|
              2[1-5]|
              45|
              8[0-5]
            )|
            4(?:
              [38]0|
              42|
              51|
              [679]\\d
            )|
            5(?:
              [056][01]|
              1[23]|
              2[034]|
              [347-9]\\d
            )|
            6(?:
              0[01]|
              [258]\\d|
              [34]0|
              6[03]
            )
          )\\d{4}
        ',
                'geographic' => '
          (?:
            2(?:
              1[01]|
              31|
              [469]\\d|
              5[0-2]|
              7[5-7]|
              89
            )|
            3(?:
              [15-79]\\d|
              2[1-5]|
              45|
              8[0-5]
            )|
            4(?:
              [38]0|
              42|
              51|
              [679]\\d
            )|
            5(?:
              [056][01]|
              1[23]|
              2[034]|
              [347-9]\\d
            )|
            6(?:
              0[01]|
              [258]\\d|
              [34]0|
              6[03]
            )
          )\\d{4}
        ',
                'mobile' => '
          7(?:
            [1-8]\\d{3}|
            9(?:
              (?:
                [03]\\d|
                2[0-7]
              )\\d|
              1(?:
                0[13-9]|
                1[0-35-9]|
                2\\d|
                3[0-8]
              )
            )
          )\\d{3}
        ',
                'pager' => '',
                'personal_number' => '',
                'specialrate' => '(90\\d{5})',
                'toll_free' => '
          (?:
            0800|
            800\\d
          )\\d{6}
        ',
                'voip' => ''
              };
my %areanames = ();
$areanames{en} = {"26759", "Molepolole",
"26728", "Letlhakane\/Orapa",
"26721", "Francistown",
"26768", "Maun",
"26757", "Mochudi",
"26743", "Palapye",
"26762", "Kasane",
"26756", "Mochudi",
"26750", "Molepolole",
"26748", "Palapye",
"267550", "Kanye",
"267524", "Lobatse\/Ramotswa",
"26723", "Francistown",
"26763", "Ghanzi",
"2673", "Gaborone",
"26754", "Kanye",
"26727", "Letlhakane\/Orapa",
"26744", "Mahalapye",
"267260", "Molepolole",
"26765", "Ghanzi\/Kgalagadi",
"26746", "Serowe",
"26725", "Selebi\-Phikwe",
"26729", "Letlhakane\/Orapa",
"26751", "Jwaneng",
"26758", "Jwaneng",
"26747", "Mahalapye",
"26724", "Francistown",
"26753", "Lobatse",
"26764", "Ghanzi\/Kgalagadi",
"26766", "Maun",
"267551", "Borolong\/Ngwaketse",
"26760", "Kasane",
"26726", "Selebi\-Phikwe",
"267520", "Lobatse",
"26749", "Palapye",
"26745", "Serowe",
"267523", "Lobatse\/Ramotswa",};
my $timezones = {
               '' => [
                       'Africa/Gaborone'
                     ]
             };

    sub new {
      my $class = shift;
      my $number = shift;
      $number =~ s/(^\+267|\D)//g;
      my $self = bless({ country_code => '267', number => $number, formatters => $formatters, validators => $validators, timezones => $timezones, areanames => \%areanames}, $class);
        return $self->is_valid() ? $self : undef;
    }
1;