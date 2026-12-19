/*
===============================================================================
Create Database and Schemas
===============================================================================
Script Purpose:
    Creates the 'datawarehouse' database and three schemas for the
    medallion layers: bronze, silver, gold.

How to run:
    With Docker this script is not needed: docker/initdb/01_init.sh does the same on first start.
    Part 1 - connect to the server's default database (e.g. 'postgres'; 'neondb' on Neon) and run it.
    Part 2 - connect to 'datawarehouse' and run it.
    (PostgreSQL has no USE statement; you switch databases by connecting.)

WARNING:
    The DROP statement in Part 1 deletes the entire 'datawarehouse' database
    and ALL its data permanently. It is commented out on purpose.
    Uncomment it only on a development environment, with backups.
===============================================================================
*/

-- Part 1: run while connected to the default database
-- DROP DATABASE IF EXISTS datawarehouse WITH (FORCE);
CREATE DATABASE datawarehouse;

-- Part 2: run while connected to 'datawarehouse'
CREATE SCHEMA IF NOT EXISTS bronze;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;