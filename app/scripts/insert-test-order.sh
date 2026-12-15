#!/bin/bash
# Insert a test order into the database the web page is using, so you can see
# a new write appear on the page. Run it before and after the cutover.
# Run on the source host:  sudo ./insert-test-order.sh          (insert)
#                          sudo ./insert-test-order.sh remove   (delete test rows)
set -euo pipefail

# --- Settings (same as migrate-mariadb-to-rds.sh) ---------------------------
REGION="eu-west-2"
PREFIX="/rds-migration"
DB="appdb"
CA="/etc/pki/rds/global-bundle.pem"

# --- Which database is the web page using? -----------------------------------
HOST=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/app/db-host" \
  --query Parameter.Value --output text)

run_sql() {
  if [ "$HOST" = "127.0.0.1" ]; then
    mysql "$DB" -e "$1"                         # local MariaDB, as root
  else
    # on RDS, as the web page's own user (read and write rows in appdb only)
    USERNAME=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/app/db-user" \
      --query Parameter.Value --output text)
    PASSWORD=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/app/db-password" \
      --with-decryption --query Parameter.Value --output text)
    MYSQL_PWD="$PASSWORD" mysql --host="$HOST" --user="$USERNAME" \
      --ssl-ca="$CA" --ssl-verify-server-cert "$DB" -e "$1"
  fi
}

if [ "$HOST" = "127.0.0.1" ]; then
  TARGET="local MariaDB"
else
  TARGET="Amazon RDS ($HOST)"
fi

# --- Remove test rows --------------------------------------------------------
if [ "${1:-}" = "remove" ]; then
  run_sql "
    DELETE o FROM orders o JOIN products p ON p.id = o.product_id WHERE p.sku LIKE 'TEST-%';
    DELETE FROM products WHERE sku LIKE 'TEST-%';"
  echo "Removed test orders from $TARGET."
  exit 0
fi

# --- Insert a test product and one order for it -------------------------------
# The high price puts it at the top of the page's revenue table.
NAME="Test product $(date +%H:%M:%S)"
SKU="TEST-$(date +%Y%m%d%H%M%S)"

run_sql "
  INSERT INTO products (sku, name, price, stock) VALUES ('$SKU', '$NAME', 9999.00, 1);
  INSERT INTO orders (customer_id, product_id, quantity, total, ordered_at)
  VALUES (1, LAST_INSERT_ID(), 1, 9999.00, NOW());"

echo "Inserted '$NAME' into $TARGET."
echo "Refresh http://localhost:8080: it is the top row of the table."
