{#- Hash-based surrogate key: md5 of the natural key(s).
    Same input always gives the same key, so facts and dims can be
    rebuilt independently and still join. -#}
{% macro surrogate_key(columns) -%}
    md5(concat_ws('|'
    {%- for col in columns -%}
        , coalesce(cast({{ col }} as text), '_null_')
    {%- endfor -%}
    ))
{%- endmacro %}

{#- Key of the "Unknown" row every dimension carries (natural key -1). -#}
{% macro unknown_key() -%}
    md5('-1')
{%- endmacro %}
