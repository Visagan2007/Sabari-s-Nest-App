-- Migration to add safe unique constraints for Sabari's Nest Application

-- 1. Prevent Double-Booking in Rooms
-- Ensures that no two profiles can occupy the same room and bed simultaneously.
-- Note: NULL values are distinct in Postgres, so users without a room won't violate this constraint.
ALTER TABLE public.profiles
ADD CONSTRAINT profiles_room_bed_key UNIQUE (room_no, bed_no);

-- 2. Prevent Duplicate Mess Opt-Ins
-- Ensures a resident cannot opt-in multiple times for the same meal on the same day.
-- This prevents race conditions from rapid UI toggling.
ALTER TABLE public.mess_opt_ins
ADD CONSTRAINT mess_opt_ins_resident_date_meal_key UNIQUE (resident_id, opt_in_date, meal_type);
