-- The task sorter's one sharing switch.
--
-- Additive and defaulted false, so every existing client starts private and an
-- older app build (which sends no such field) keeps working untouched: nothing
-- reads the column unless a client turns it on from the Task sorter screen.
ALTER TABLE "User" ADD COLUMN "task_sorter_shared" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "User" ADD COLUMN "task_sorter_shared_at" TIMESTAMP(3);
