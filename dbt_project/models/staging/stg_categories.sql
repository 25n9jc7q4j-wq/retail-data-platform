select
    category_id,
    initcap({{ clean_text('category_name') }})   as category_name,
    {{ clean_text('description') }}              as description,
    created_at,
    updated_at
from {{ source('staging', 'categories') }}
