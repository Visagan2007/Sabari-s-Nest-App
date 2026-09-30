-- ============================================================
-- Sabari's Nest - Task 1: Outpasses Table
-- ============================================================

CREATE TABLE IF NOT EXISTS public.outpasses (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    leave_type TEXT NOT NULL DEFAULT 'Day Out',
    -- e.g., 'Day Out', 'Weekend', 'Night Out', 'Emergency', 'Late Curfew'
    destination TEXT NOT NULL,
    purpose TEXT,
    departure_time TIMESTAMPTZ NOT NULL,
    return_time TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending',
    -- 'pending', 'approved', 'rejected', 'completed'
    qr_code_data TEXT,
    -- JSON payload for QR generation (student_id, name, room, validity)
    approved_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    -- Warden/Admin who approved
    created_at TIMESTAMPTZ DEFAULT timezone('utc', now()),
    updated_at TIMESTAMPTZ DEFAULT timezone('utc', now())
);

-- Enable RLS
ALTER TABLE public.outpasses ENABLE ROW LEVEL SECURITY;

-- Students can view their own outpasses
DROP POLICY IF EXISTS "Students can view their own outpasses" ON public.outpasses;
CREATE POLICY "Students can view their own outpasses"
    ON public.outpasses FOR SELECT
    USING (student_id = auth.uid());

-- Students can insert their own outpass requests
DROP POLICY IF EXISTS "Students can create their own outpass requests" ON public.outpasses;
CREATE POLICY "Students can create their own outpass requests"
    ON public.outpasses FOR INSERT
    WITH CHECK (student_id = auth.uid());

-- Admins and Wardens have full access
DROP POLICY IF EXISTS "Admins have full access to outpasses" ON public.outpasses;
CREATE POLICY "Admins have full access to outpasses"
    ON public.outpasses FOR ALL
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) IN ('admin', 'warden', 'staff')
    );

-- ============================================================
-- Sabari's Nest - Task 2: Complaints / Maintenance Tickets
-- ============================================================

CREATE TABLE IF NOT EXISTS public.complaints (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    student_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    category TEXT NOT NULL DEFAULT 'Other',
    -- 'Plumbing', 'Electrical', 'Wi-Fi', 'Cleaning', 'Food', 'Other'
    title TEXT NOT NULL,
    description TEXT,
    priority TEXT NOT NULL DEFAULT 'medium',
    -- 'low', 'medium', 'high'
    status TEXT NOT NULL DEFAULT 'open',
    -- 'open', 'in_progress', 'resolved'
    assigned_to UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
    -- Staff member assigned to resolve
    resolution_notes TEXT,
    created_at TIMESTAMPTZ DEFAULT timezone('utc', now()),
    updated_at TIMESTAMPTZ DEFAULT timezone('utc', now())
);

-- Enable RLS
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;

-- Students can view their own complaints
DROP POLICY IF EXISTS "Students can view their own complaints" ON public.complaints;
CREATE POLICY "Students can view their own complaints"
    ON public.complaints FOR SELECT
    USING (student_id = auth.uid());

-- Students can create complaints
DROP POLICY IF EXISTS "Students can create complaints" ON public.complaints;
CREATE POLICY "Students can create complaints"
    ON public.complaints FOR INSERT
    WITH CHECK (student_id = auth.uid());

-- Admins and staff can view and manage (update/delete) complaints but cannot create new ones

-- First, drop the old 'full access' policy if it exists from a previous run
DROP POLICY IF EXISTS "Admins have full access to complaints" ON public.complaints;

DROP POLICY IF EXISTS "Admins can view complaints" ON public.complaints;
CREATE POLICY "Admins can view complaints"
    ON public.complaints FOR SELECT
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) IN ('admin', 'warden', 'staff')
    );

DROP POLICY IF EXISTS "Admins can update complaints" ON public.complaints;
CREATE POLICY "Admins can update complaints"
    ON public.complaints FOR UPDATE
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) IN ('admin', 'warden', 'staff')
    );

DROP POLICY IF EXISTS "Admins can delete complaints" ON public.complaints;
CREATE POLICY "Admins can delete complaints"
    ON public.complaints FOR DELETE
    USING (
        (SELECT role FROM public.profiles WHERE id = auth.uid()) IN ('admin', 'warden', 'staff')
    );

-- ============================================================
-- Indexes for performance
-- ============================================================

CREATE INDEX IF NOT EXISTS idx_outpasses_student_id ON public.outpasses(student_id);
CREATE INDEX IF NOT EXISTS idx_outpasses_status ON public.outpasses(status);
CREATE INDEX IF NOT EXISTS idx_complaints_student_id ON public.complaints(student_id);
CREATE INDEX IF NOT EXISTS idx_complaints_status ON public.complaints(status);
