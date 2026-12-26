-- Allow assigned vendor accounts to create signed URLs for the order images
-- attached to their own vendor jobs. The SECURITY DEFINER helper avoids
-- storage.objects policy subqueries being blocked by RLS on app tables.
CREATE OR REPLACE FUNCTION public.vendor_portal_can_read_order_reference(p_storage_path text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.order_attachments a
    JOIN public.order_vendor_jobs j ON j.order_id = a.order_id
    WHERE a.storage_path = p_storage_path
      AND (
        public.orderhub_can_manage_vendor_portal()
        OR public.vendor_portal_is_assigned(j.id)
      )
  );
$function$;

REVOKE ALL ON FUNCTION public.vendor_portal_can_read_order_reference(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vendor_portal_can_read_order_reference(text) TO authenticated;

DROP POLICY IF EXISTS vendor_portal_read_assigned_order_references ON storage.objects;
CREATE POLICY vendor_portal_read_assigned_order_references
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'order-references'
  AND public.vendor_portal_can_read_order_reference(name)
);
