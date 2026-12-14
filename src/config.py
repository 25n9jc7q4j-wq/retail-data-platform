"""Loads settings from .env and describes the tables the pipeline moves."""
import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv
from sqlalchemy.engine import URL

PROJECT_ROOT = Path(__file__).resolve().parent.parent
LOG_DIR = PROJECT_ROOT / "logs"
DDL_FILE = PROJECT_ROOT / "sql" / "warehouse_ddl.sql"

load_dotenv(PROJECT_ROOT / ".env")

SOURCE_SCHEMA = "shop"
STAGING_SCHEMA = "staging"
ETL_SCHEMA = "etl"


class ConfigError(Exception):
    pass


@dataclass(frozen=True)
class DBConfig:
    label: str
    host: str
    port: int
    name: str
    user: str
    password: str
    sslmode: str

    def url(self) -> URL:
        return URL.create(
            "postgresql+psycopg2",
            username=self.user,
            password=self.password,
            host=self.host,
            port=self.port,
            database=self.name,
        )

    def safe_description(self) -> str:
        """Connection info that is safe to print in logs (no password)."""
        return f"{self.user}@{self.host}:{self.port}/{self.name}"


def _db_config(prefix: str, label: str, default_ssl: str) -> DBConfig:
    required = ["HOST", "PORT", "NAME", "USER", "PASSWORD"]
    missing = [f"{prefix}_{k}" for k in required if not os.getenv(f"{prefix}_{k}")]
    if missing:
        raise ConfigError(f"Missing settings in .env: {', '.join(missing)}")
    return DBConfig(
        label=label,
        host=os.environ[f"{prefix}_HOST"],
        port=int(os.environ[f"{prefix}_PORT"]),
        name=os.environ[f"{prefix}_NAME"],
        user=os.environ[f"{prefix}_USER"],
        password=os.environ[f"{prefix}_PASSWORD"],
        sslmode=os.getenv(f"{prefix}_SSLMODE", default_ssl),
    )


def source_config() -> DBConfig:
    return _db_config("SOURCE_DB", "source", "require")


def warehouse_config() -> DBConfig:
    return _db_config("WAREHOUSE_DB", "warehouse", "prefer")


CHUNK_SIZE = int(os.getenv("CHUNK_SIZE", "5000"))
RETRY_ATTEMPTS = int(os.getenv("RETRY_ATTEMPTS", "3"))
RETRY_WAIT_SECONDS = float(os.getenv("RETRY_WAIT_SECONDS", "5"))


@dataclass(frozen=True)
class TableSpec:
    name: str
    primary_key: str
    load_type: str          # "full" or "incremental"
    columns: tuple


# Order matters only for readability of the logs: small lookup tables first.
TABLES = [
    TableSpec("categories", "category_id", "full",
              ("category_id", "category_name", "description", "created_at", "updated_at")),
    TableSpec("products", "product_id", "full",
              ("product_id", "category_id", "sku", "product_name", "unit_price", "cost_price",
               "is_active", "created_at", "updated_at")),
    TableSpec("customers", "customer_id", "incremental",
              ("customer_id", "first_name", "last_name", "email", "phone", "signup_date",
               "is_active", "created_at", "updated_at")),
    TableSpec("addresses", "address_id", "incremental",
              ("address_id", "customer_id", "address_type", "address_line", "city", "state",
               "country", "postal_code", "is_default", "created_at", "updated_at")),
    TableSpec("orders", "order_id", "incremental",
              ("order_id", "customer_id", "shipping_address_id", "order_date", "status",
               "total_amount", "created_at", "updated_at")),
    TableSpec("order_items", "order_item_id", "incremental",
              ("order_item_id", "order_id", "product_id", "quantity", "unit_price",
               "discount_pct", "created_at", "updated_at")),
    TableSpec("payments", "payment_id", "incremental",
              ("payment_id", "order_id", "payment_method", "payment_status", "amount",
               "transaction_ref", "paid_at", "created_at", "updated_at")),
]

TABLES_BY_NAME = {t.name: t for t in TABLES}
