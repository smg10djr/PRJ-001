# REF-002 · Stock DocType 72개 원본 색인

[논리 ERD](PRJ-001-REF-002-ERD.md) · [필드](fields.csv) · [관계](relations.csv)

이름을 누르면 고정 커밋의 정의가 열린다. 필드는 화면 배치 요소를 포함하며 L/T/D는 Link, Table, Dynamic Link의 개수다. unique는 JSON의 단일 필드 선언만 센다. Bin의 복합 제약은 별도 Python 코드에 있다.

## Document (37)

| DocType | 필드 | L/T/D | autoname | unique |
|---|---:|---|---|---|
| [Batch](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/batch/batch.json) | 27 | 5/0/1 | field:batch_id | batch_id |
| [Bin](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.json) | 20 | 3/0/0 | hash | — |
| [Closing Stock Balance](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/closing_stock_balance/closing_stock_balance.json) | 14 | 7/0/0 | naming_series: | — |
| [Customs Tariff Number](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/customs_tariff_number/customs_tariff_number.json) | 2 | 0/0/0 | field:tariff_number | tariff_number |
| [Delivery Note](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.json) | 157 | 34/5/0 | naming_series: | — |
| [Delivery Trip](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_trip/delivery_trip.json) | 23 | 7/1/0 | naming_series: | — |
| [Inventory Dimension](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/inventory_dimension/inventory_dimension.json) | 24 | 2/0/0 | field:dimension_name | dimension_name |
| [Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item/item.json) | 107 | 14/8/0 | field:item_code | item_code |
| [Item Alternative](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_alternative/item_alternative.json) | 6 | 2/0/0 | — | — |
| [Item Attribute](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_attribute/item_attribute.json) | 11 | 0/1/0 | field:attribute_name | attribute_name |
| [Item Manufacturer](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_manufacturer/item_manufacturer.json) | 7 | 2/0/0 | — | — |
| [Item Price](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_price/item_price.json) | 27 | 8/0/0 | hash | — |
| [Landed Cost Voucher](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/landed_cost_voucher/landed_cost_voucher.json) | 18 | 2/3/0 | naming_series: | — |
| [Manufacturer](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/manufacturer/manufacturer.json) | 11 | 1/0/0 | field:short_name | short_name |
| [Material Request](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/material_request/material_request.json) | 39 | 11/1/0 | naming_series: | — |
| [Packing Slip](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/packing_slip/packing_slip.json) | 22 | 5/1/0 | MAT-PAC-.YYYY.-.##### | — |
| [Pick List](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list/pick_list.json) | 29 | 6/1/0 | naming_series: | — |
| [Price List](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/price_list/price_list.json) | 9 | 1/1/0 | field:price_list_name | price_list_name |
| [Purchase Receipt](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.json) | 148 | 29/4/0 | naming_series: | — |
| [Putaway Rule](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/putaway_rule/putaway_rule.json) | 12 | 5/0/0 | PUT-.#### | — |
| [Quality Inspection](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quality_inspection/quality_inspection.json) | 30 | 9/1/1 | naming_series: | — |
| [Quality Inspection Parameter](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quality_inspection_parameter/quality_inspection_parameter.json) | 3 | 1/0/0 | field:parameter | parameter |
| [Quality Inspection Parameter Group](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quality_inspection_parameter_group/quality_inspection_parameter_group.json) | 1 | 0/0/0 | field:group_name | group_name |
| [Quality Inspection Template](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quality_inspection_template/quality_inspection_template.json) | 2 | 0/1/0 | field:quality_inspection_template_name | quality_inspection_template_name |
| [Repost Item Valuation](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/repost_item_valuation/repost_item_valuation.json) | 31 | 5/0/1 | hash | — |
| [Serial No](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/serial_no/serial_no.json) | 32 | 11/0/0 | field:serial_no | serial_no |
| [Serial and Batch Bundle](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/serial_and_batch_bundle/serial_and_batch_bundle.json) | 29 | 6/1/1 | hash | — |
| [Shipment](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/shipment/shipment.json) | 56 | 14/2/0 | SHIPMENT-.##### | — |
| [Shipment Parcel Template](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/shipment_parcel_template/shipment_parcel_template.json) | 5 | 0/0/0 | field:parcel_template_name | parcel_template_name |
| [Stock Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_entry/stock_entry.json) | 82 | 26/2/0 | naming_series: | — |
| [Stock Entry Type](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_entry_type/stock_entry_type.json) | 3 | 0/0/0 | Prompt | — |
| [Stock Ledger Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_ledger_entry/stock_ledger_entry.json) | 35 | 7/0/1 | hash | — |
| [Stock Reconciliation](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reconciliation/stock_reconciliation.json) | 24 | 5/1/0 | naming_series: | — |
| [Stock Reservation Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.json) | 29 | 6/1/2 | MAT-SRE-.YYYY.-.##### | — |
| [UOM Category](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/uom_category/uom_category.json) | 1 | 0/0/0 | field:category_name | — |
| [Warehouse](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/warehouse/warehouse.json) | 32 | 6/0/0 | — | — |
| [Warehouse Type](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/warehouse_type/warehouse_type.json) | 1 | 0/0/0 | Prompt | — |

## Child (30)

| DocType | 필드 | L/T/D | autoname | unique |
|---|---:|---|---|---|
| [Delivery Note Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note_item/delivery_note_item.json) | 108 | 20/0/0 | hash | — |
| [Delivery Stop](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_stop/delivery_stop.json) | 24 | 5/0/0 | — | — |
| [Item Attribute Value](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_attribute_value/item_attribute_value.json) | 2 | 0/0/0 | — | — |
| [Item Barcode](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_barcode/item_barcode.json) | 3 | 1/0/0 | hash | barcode |
| [Item Customer Detail](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_customer_detail/item_customer_detail.json) | 3 | 2/0/0 | hash | — |
| [Item Default](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_default/item_default.json) | 19 | 12/0/0 | — | — |
| [Item Quality Inspection Parameter](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_quality_inspection_parameter/item_quality_inspection_parameter.json) | 9 | 2/0/0 | hash | — |
| [Item Reorder](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_reorder/item_reorder.json) | 5 | 2/0/0 | hash | — |
| [Item Supplier](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_supplier/item_supplier.json) | 2 | 1/0/0 | — | — |
| [Item Tax](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_tax/item_tax.json) | 5 | 2/0/0 | — | — |
| [Item Variant](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_variant/item_variant.json) | 2 | 1/0/0 | — | — |
| [Item Variant Attribute](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_variant_attribute/item_variant_attribute.json) | 11 | 2/0/0 | — | — |
| [Item Website Specification](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_website_specification/item_website_specification.json) | 2 | 0/0/0 | — | — |
| [Landed Cost Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/landed_cost_item/landed_cost_item.json) | 14 | 2/0/1 | — | — |
| [Landed Cost Purchase Receipt](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/landed_cost_purchase_receipt/landed_cost_purchase_receipt.json) | 6 | 1/0/1 | — | — |
| [Landed Cost Taxes and Charges](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/landed_cost_taxes_and_charges/landed_cost_taxes_and_charges.json) | 12 | 2/0/0 | — | — |
| [Material Request Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/material_request_item/material_request_item.json) | 54 | 15/0/0 | hash | — |
| [Packed Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/packed_item/packed_item.json) | 36 | 7/0/0 | — | — |
| [Packing Slip Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/packing_slip_item/packing_slip_item.json) | 15 | 4/0/0 | hash | — |
| [Pick List Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list_item/pick_list_item.json) | 37 | 8/0/0 | — | — |
| [Price List Country](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/price_list_country/price_list_country.json) | 1 | 1/0/0 | — | — |
| [Purchase Receipt Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt_item/purchase_receipt_item.json) | 129 | 29/0/0 | hash | — |
| [Quality Inspection Reading](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quality_inspection_reading/quality_inspection_reading.json) | 26 | 2/0/0 | hash | — |
| [Serial and Batch Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/serial_and_batch_entry/serial_and_batch_entry.json) | 22 | 4/0/0 | — | — |
| [Shipment Delivery Note](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/shipment_delivery_note/shipment_delivery_note.json) | 2 | 1/0/0 | — | — |
| [Shipment Parcel](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/shipment_parcel/shipment_parcel.json) | 5 | 0/0/0 | — | — |
| [Stock Entry Detail](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_entry_detail/stock_entry_detail.json) | 72 | 20/0/0 | hash | — |
| [Stock Reconciliation Item](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reconciliation_item/stock_reconciliation_item.json) | 33 | 7/0/0 | — | — |
| [UOM Conversion Detail](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/uom_conversion_detail/uom_conversion_detail.json) | 2 | 1/0/0 | hash | — |
| [Variant Field](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/variant_field/variant_field.json) | 1 | 0/0/0 | — | — |

## Single (5)

| DocType | 필드 | L/T/D | autoname | unique |
|---|---:|---|---|---|
| [Delivery Settings](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_settings/delivery_settings.json) | 6 | 2/0/0 | — | — |
| [Item Variant Settings](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item_variant_settings/item_variant_settings.json) | 5 | 0/1/0 | — | — |
| [Quick Stock Balance](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/quick_stock_balance/quick_stock_balance.json) | 12 | 2/0/0 | — | — |
| [Stock Reposting Settings](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reposting_settings/stock_reposting_settings.json) | 11 | 1/0/0 | — | — |
| [Stock Settings](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_settings/stock_settings.json) | 75 | 7/0/0 | — | — |

