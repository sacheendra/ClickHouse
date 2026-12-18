#!/usr/bin/env bash
# Tags: no-replicated-database, no-shared-merge-tree
# This test requires Atomic databases and a non-replicated MergeTree with a local inline disk.

CUR_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=../shell_config.sh
. "$CUR_DIR"/../shell_config.sh

EAGER_DB=$CLICKHOUSE_DATABASE_1
LAZY_DB=$CLICKHOUSE_DATABASE_2
DISK_PATH="${CLICKHOUSE_DISKS_FILES}/${CLICKHOUSE_TEST_UNIQUE_NAME}_lazy/"

COLD_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
HOT_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
INHERITED_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
BAD_UUID=$($CLICKHOUSE_CLIENT -q 'SELECT generateUUIDv4()')
USER_NAME="u_${CLICKHOUSE_DATABASE}_lazy"

trap '$CLICKHOUSE_CLIENT -q "DROP USER IF EXISTS $USER_NAME"' EXIT

$CLICKHOUSE_CLIENT --multiline -q "
DROP DATABASE IF EXISTS $EAGER_DB SYNC;
DROP DATABASE IF EXISTS $LAZY_DB SYNC;
CREATE DATABASE $EAGER_DB ENGINE = Atomic;
CREATE DATABASE $LAZY_DB ENGINE = Atomic SETTINGS lazy_load_tables = 1;

ATTACH TABLE $EAGER_DB.invalid UUID '$BAD_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n
    SETTINGS lazy_load = 1, disk = disk(type = local, path = '${CLICKHOUSE_USER_FILES}/${CLICKHOUSE_TEST_UNIQUE_NAME}_invalid/'); -- { serverError BAD_ARGUMENTS }
ATTACH TABLE $EAGER_DB.invalid_key UUID '$BAD_UUID' (a UInt64, b UInt64) ENGINE = MergeTree ORDER BY a PRIMARY KEY b
    SETTINGS lazy_load = 1; -- { serverError BAD_ARGUMENTS }
SELECT count() FROM system.tables WHERE database = '$EAGER_DB' AND name = 'invalid_key';
CREATE TABLE $EAGER_DB.invalid_key (a UInt64) ENGINE = MergeTree ORDER BY a;
DROP TABLE $EAGER_DB.invalid_key SYNC;

CREATE USER $USER_NAME IDENTIFIED WITH no_password;
GRANT CREATE TABLE ON $EAGER_DB.* TO $USER_NAME;
GRANT TABLE ENGINE ON MergeTree TO $USER_NAME;
"

# The source grant is checked before contacting the inline disk or publishing the table.
${CLICKHOUSE_CLIENT/--database=$CLICKHOUSE_DATABASE/--database=$EAGER_DB} --user "$USER_NAME" -q "
ATTACH TABLE $EAGER_DB.denied UUID '$BAD_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n
    SETTINGS lazy_load = 1, disk = disk(type = object_storage, object_storage_type = s3,
        endpoint = 'http://localhost:11111/test/${CLICKHOUSE_TEST_UNIQUE_NAME}_denied/',
        access_key_id = 'clickhouse', secret_access_key = 'clickhouse');
" 2>&1 | grep -om1 -F 'READ, WRITE ON S3'

$CLICKHOUSE_CLIENT --multiline -q "
EXISTS TABLE $EAGER_DB.denied;
ATTACH TABLE $EAGER_DB.cold UUID '$COLD_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n
    SETTINGS lazy_load = 1, disk = disk(type = local, path = '$DISK_PATH');
ATTACH TABLE $LAZY_DB.hot UUID '$HOT_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 0;
ATTACH TABLE $LAZY_DB.inherited UUID '$INHERITED_UUID' (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 'auto';

SELECT name, engine, empty(data_paths), metadata_version FROM system.tables
    WHERE database = '$EAGER_DB' AND name = 'cold';
SELECT name, engine FROM system.tables WHERE database = '$LAZY_DB' ORDER BY name;
SELECT count() FROM $EAGER_DB.cold;
SELECT name, engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'cold';
INSERT INTO $EAGER_DB.cold VALUES (42);

CREATE TABLE $EAGER_DB.created (n UInt64) ENGINE = MergeTree ORDER BY n SETTINGS lazy_load = 1;
SELECT engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'created';
DETACH TABLE $EAGER_DB.created SYNC;
ATTACH TABLE $EAGER_DB.created;
SELECT engine FROM system.tables WHERE database = '$EAGER_DB' AND name = 'created';

DETACH DATABASE $EAGER_DB;
ATTACH DATABASE $EAGER_DB;
DETACH DATABASE $LAZY_DB;
ATTACH DATABASE $LAZY_DB;
SELECT name, engine FROM system.tables WHERE database = '$EAGER_DB' ORDER BY name;
SELECT name, engine FROM system.tables WHERE database = '$LAZY_DB' ORDER BY name;
SELECT count() FROM system.parts WHERE database = '$EAGER_DB' AND table = 'cold' AND active;
SELECT n FROM $EAGER_DB.cold;
SELECT count() FROM system.parts WHERE database = '$EAGER_DB' AND table = 'cold' AND active;

DROP TABLE $EAGER_DB.created SYNC;
DROP DATABASE $EAGER_DB SYNC;
DROP DATABASE $LAZY_DB SYNC;
"
