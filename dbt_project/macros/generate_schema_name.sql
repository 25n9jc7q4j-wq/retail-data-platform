{#- Use the schema names exactly as written in dbt_project.yml
    ("stg", "analytics") instead of dbt's default "analytics_stg". -#}
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}{{ target.schema }}{%- else -%}{{ custom_schema_name | trim }}{%- endif -%}
{%- endmacro %}
