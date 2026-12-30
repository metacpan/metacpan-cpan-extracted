#
# This file is part of Config-Model-Itself
#
# This software is Copyright (c) 2007-2026 by Dominique Dumont.
#
# This is free software, licensed under:
#
#   The GNU Lesser General Public License, Version 2.1, February 1999
#
#    Copyright (c) 2007-2011 Dominique Dumont.
#
#    This file is part of Config-Model-Itself.
#
#    Config-Model-Itself is free software; you can redistribute it
#    and/or modify it under the terms of the GNU Lesser Public License
#    as published by the Free Software Foundation; either version 2.1
#    of the License, or (at your option) any later version.
#
#    Config-Model-Itself is distributed in the hope that it will be
#    useful, but WITHOUT ANY WARRANTY; without even the implied
#    warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
#    See the GNU Lesser Public License for more details.
#
#    You should have received a copy of the GNU Lesser Public License
#    along with Config-Model-Itself; if not, write to the Free Software
#    Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA

use strict;
use warnings;

return [
    [
        name => "Itself::WarpableElement",

        include => 'Itself::CommonElement',

        element => [
          {
            level => 'hidden',
            name => 'allow_keys_from',
            type => 'leaf',
            value_type => 'uniline',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "hash"',
                },
              ],
            },
          },
          {
            alias => 'allow_keys_from',
            name => 'allow_keys_matching',
          },
          {
            alias => 'allow_keys_from',
            name => 'follow_keys_from',
          },
          {
            alias => 'allow_keys_from',
            name => 'warn_if_key_match',
          },
          {
            alias => 'allow_keys_from',
            name => 'warn_unless_key_match',
          },
          {
            level => 'hidden',
            name => 'ordered',
            type => 'leaf',
            value_type => 'boolean',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "hash" or $t eq "check_list"',
                },
              ],
            },
          },
          {
            cargo => {
              type => 'leaf',
              value_type => 'string',
            },
            level => 'hidden',
            name => 'default_keys',
            type => 'list',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "hash"',
                },
              ],
            },
          },
          {
            alias => 'default_keys',
            name => 'auto_create_keys',
          },
          {
            alias => 'default_keys',
            name => 'allow_keys',
          },
          {
            level => 'hidden',
            name => 'auto_create_ids',
            type => 'leaf',
            value_type => 'string',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "list"',
                },
              ],
            },
          },
          {
            level => 'hidden',
            name => 'max_nb',
            type => 'leaf',
            value_type => 'integer',
            warp => {
              follow => {
                type => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$type eq "hash"',
                },
              ],
            },
          },
          {
            cargo => {
              type => 'leaf',
              value_type => 'string',
            },
            index_type => 'string',
            level => 'hidden',
            name => 'replace',
            type => 'hash',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "leaf" or $t eq "check_list"',
                },
              ],
            },
          },
          {
            choice => [
              'allow',
              'suppress',
              'warn',
              'forbid',
            ],
            level => 'hidden',
            name => 'duplicates',
            type => 'leaf',
            upstream_default => 'allow',
            value_type => 'enum',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "hash" or $t eq "list"',
                },
              ],
            },
          },
          {
            cargo => {
              type => 'leaf',
              value_type => 'string',
            },
            index_type => 'string',
            level => 'hidden',
            name => 'help',
            type => 'hash',
            warp => {
              follow => {
                t => '?type',
              },
              rules => [
                {
                  apply => {
                    level => 'normal',
                  },
                  when => '$t eq "leaf" or $t eq "check_list"',
                },
              ],
            },
          },
        ],

        'description' => [
            follow_keys_from => 'this hash contains the same keys as the hash pointed by the path string',
            allow_keys_from => 'this hash allows keys from the keys of the hash pointed by the path string',
            ordered => 'keep track of the order of the elements of this hash',
            default_keys => 'default keys hashes.',
            auto_create_keys => 'always create a set of keys specified in this list',
            auto_create_ids => 'always create the number of id specified in this integer',
            allow_keys => 'specify a set of allowed keys',
            allow_keys_matching => 'Keys must match the specified regular expression.',
            help => 'Specify help string applicable to values. The keys are regexp matched to the beginning of the value. See C<help> parameter of L<Config::Model::Value/DESCRIPTION> for more possibilities',
            replace => 'Used for enum to substitute one value with another. This parameter must be used to enable user to upgrade a configuration with obsolete values. The old value is the key of the hash, the new one is the value of the hash',
            warn_if_key_match => 'Warn user if a key is created matching this regular expression',
            warn_unless_key_match => 'Warn user if a key is created not matching this regular expression',
            duplicates => 'Specify the policy regarding duplicated values stored in the list or as hash values (valid only when cargo type is "leaf"). The policy can be "allow" (default), "suppress", "warn" (which offers the possibility to apply a fix), "forbid".',
        ],
    ],

];
