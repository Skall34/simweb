<?php
/*
-------------------------------------------------------------
 Script : format_heures.php
 Emplacement : includes/

 Description :
 Écrit une durée en secondes sous la forme « 28 h 15 » (Mes vols, Mon compte).
-------------------------------------------------------------
*/
function format_heures(int $secondes): string
{
    return sprintf('%d h %02d', intdiv($secondes, 3600), intdiv($secondes % 3600, 60));
}
