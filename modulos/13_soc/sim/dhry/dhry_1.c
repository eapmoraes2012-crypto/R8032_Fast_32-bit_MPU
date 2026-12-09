/*
 ****************************************************************************
 *
 *                   "DHRYSTONE" Benchmark Program
 *                   -----------------------------
 *                                                                            
 *  Version:    C, Version 2.1
 *                                                                            
 *  File:       dhry_1.c (part 2 of 3)
 *
 *  Date:       May 25, 1988
 *
 *  Author:     Reinhold P. Weicker
 *
 ****************************************************************************
 */

#include "dhry.h"

/* Global Variables: */

Rec_Pointer     Ptr_Glob,
		Next_Ptr_Glob;
int             Int_Glob;
Boolean         Bool_Glob;
char            Ch_1_Glob,
		Ch_2_Glob;
int             Arr_1_Glob [50];
int             Arr_2_Glob [50] [50];


/* R8032 port (2026-12): bare metal, no printf / scanf / timer. The testbench (../tb_bench.v) counts the clocks from mark_start()
   (address 80h) to the end (40h); main() checks the final values listed by the original program and writes RESULT (50h) = 600Dh if all
   are right. Rec_Type records are static (no malloc). Everything else, including Proc_1 .. Proc_8 and Func_1 .. Func_3, is unchanged. */
#include <string.h>
#ifndef REG
#define REG
#endif
extern void mark_start (void);
extern unsigned int result;
static Rec_Type Rec_A, Rec_B;
#ifndef NRUNS
#define NRUNS 200
#endif

int main (void)
{
        One_Fifty       Int_1_Loc;
  REG   One_Fifty       Int_2_Loc;
        One_Fifty       Int_3_Loc;
  REG   char            Ch_Index;
        Enumeration     Enum_Loc;
        Str_30          Str_1_Loc;
        Str_30          Str_2_Loc;
  REG   int             Run_Index;
  REG   int             Number_Of_Runs;
  int ok;

  Next_Ptr_Glob = &Rec_A;
  Ptr_Glob = &Rec_B;
  Ptr_Glob->Ptr_Comp                    = Next_Ptr_Glob;
  Ptr_Glob->Discr                       = Ident_1;
  Ptr_Glob->variant.var_1.Enum_Comp     = Ident_3;
  Ptr_Glob->variant.var_1.Int_Comp      = 40;
  strcpy (Ptr_Glob->variant.var_1.Str_Comp, "DHRYSTONE PROGRAM, SOME STRING");
  strcpy (Str_1_Loc, "DHRYSTONE PROGRAM, 1'ST STRING");
  Arr_2_Glob [8][7] = 10;
  Number_Of_Runs = NRUNS;

  mark_start ();                              /* start of the measurement */

  for (Run_Index = 1; Run_Index <= Number_Of_Runs; ++Run_Index)
  {
    Proc_5();
    Proc_4();
    Int_1_Loc = 2;
    Int_2_Loc = 3;
    strcpy (Str_2_Loc, "DHRYSTONE PROGRAM, 2'ND STRING");
    Enum_Loc = Ident_2;
    Bool_Glob = ! Func_2 (Str_1_Loc, Str_2_Loc);
    while (Int_1_Loc < Int_2_Loc)
    {
      Int_3_Loc = 5 * Int_1_Loc - Int_2_Loc;
      Proc_7 (Int_1_Loc, Int_2_Loc, &Int_3_Loc);
      Int_1_Loc += 1;
    }
    Proc_8 (Arr_1_Glob, Arr_2_Glob, Int_1_Loc, Int_3_Loc);
    Proc_1 (Ptr_Glob);
    for (Ch_Index = 'A'; Ch_Index <= Ch_2_Glob; ++Ch_Index)
    {
      if (Enum_Loc == Func_1 (Ch_Index, 'C'))
      {
        Proc_6 (Ident_1, &Enum_Loc);
        strcpy (Str_2_Loc, "DHRYSTONE PROGRAM, 3'RD STRING");
        Int_2_Loc = Run_Index;
        Int_Glob = Run_Index;
      }
    }
    Int_2_Loc = Int_2_Loc * Int_1_Loc;
    Int_1_Loc = Int_2_Loc / Int_3_Loc;
    Int_2_Loc = 7 * (Int_2_Loc - Int_3_Loc) - Int_1_Loc;
    Proc_2 (&Int_1_Loc);
  }

  /* end of the measurement (a few hundred clocks of checks below) */
  ok = Int_Glob == 5 && Bool_Glob == 1 && Ch_1_Glob == 'A' && Ch_2_Glob == 'B' && Arr_1_Glob[8] == 7 && Arr_2_Glob[8][7] == NRUNS + 10
    && Ptr_Glob->Ptr_Comp == Next_Ptr_Glob->Ptr_Comp && Ptr_Glob->Discr == 0 && Ptr_Glob->variant.var_1.Enum_Comp == 2
    && Ptr_Glob->variant.var_1.Int_Comp == 17 && !strcmp (Ptr_Glob->variant.var_1.Str_Comp, "DHRYSTONE PROGRAM, SOME STRING")
    && Next_Ptr_Glob->Discr == 0 && Next_Ptr_Glob->variant.var_1.Enum_Comp == 1 && Next_Ptr_Glob->variant.var_1.Int_Comp == 18
    && !strcmp (Next_Ptr_Glob->variant.var_1.Str_Comp, "DHRYSTONE PROGRAM, SOME STRING")
    && Int_1_Loc == 5 && Int_2_Loc == 13 && Int_3_Loc == 7 && Enum_Loc == 1
    && !strcmp (Str_1_Loc, "DHRYSTONE PROGRAM, 1'ST STRING") && !strcmp (Str_2_Loc, "DHRYSTONE PROGRAM, 2'ND STRING");
  result = ok ? 0x600D : 0x0BAD;
  return 0;
}

void Proc_1 (Rec_Pointer Ptr_Val_Par)
		/******************/

		/* executed once */
{
	REG Rec_Pointer Next_Record = Ptr_Val_Par->Ptr_Comp;  
	/* == Ptr_Glob_Next */
	/* Local variable, initialized with Ptr_Val_Par->Ptr_Comp,    */
	/* corresponds to "rename" in Ada, "with" in Pascal           */

	structassign (*Ptr_Val_Par->Ptr_Comp, *Ptr_Glob); 
	Ptr_Val_Par->variant.var_1.Int_Comp = 5;
	Next_Record->variant.var_1.Int_Comp 
		= Ptr_Val_Par->variant.var_1.Int_Comp;
	Next_Record->Ptr_Comp = Ptr_Val_Par->Ptr_Comp;
	Proc_3 (&Next_Record->Ptr_Comp);
	/* Ptr_Val_Par->Ptr_Comp->Ptr_Comp 
	   == Ptr_Glob->Ptr_Comp */
	if (Next_Record->Discr == Ident_1)
	      /* then, executed */
	{
		Next_Record->variant.var_1.Int_Comp = 6;
		Proc_6 (Ptr_Val_Par->variant.var_1.Enum_Comp, 
					&Next_Record->variant.var_1.Enum_Comp);
		Next_Record->Ptr_Comp = Ptr_Glob->Ptr_Comp;
		Proc_7 (Next_Record->variant.var_1.Int_Comp, 10, 
					&Next_Record->variant.var_1.Int_Comp);
	}
	else /* not executed */
	      structassign (*Ptr_Val_Par, *Ptr_Val_Par->Ptr_Comp);
} /* Proc_1 */


void Proc_2 (One_Fifty *Int_Par_Ref)
		/******************/
		/* executed once */
		/* *Int_Par_Ref == 1, becomes 4 */

{
	One_Fifty  Int_Loc;  
	Enumeration   Enum_Loc;

	Int_Loc = *Int_Par_Ref + 10;
	do /* executed once */
	      if (Ch_1_Glob == 'A')
		    /* then, executed */
	      {
		      Int_Loc -= 1;
		      *Int_Par_Ref = Int_Loc - Int_Glob;
		      Enum_Loc = Ident_1;
	      } /* if */
	while (Enum_Loc != Ident_1); /* true */
} /* Proc_2 */


void Proc_3 (Rec_Pointer *Ptr_Ref_Par)
		/******************/
		/* executed once */
		/* Ptr_Ref_Par becomes Ptr_Glob */


{
	if (Ptr_Glob != Null)
	      /* then, executed */
	      *Ptr_Ref_Par = Ptr_Glob->Ptr_Comp;
	Proc_7 (10, Int_Glob, &Ptr_Glob->variant.var_1.Int_Comp);
} /* Proc_3 */


void Proc_4 (void) /* without parameters */
		/*******/
		/* executed once */
{
	Boolean Bool_Loc;

	Bool_Loc = Ch_1_Glob == 'A';
	Bool_Glob = Bool_Loc | Bool_Glob;
	Ch_2_Glob = 'B';
} /* Proc_4 */


void Proc_5 (void) /* without parameters */
		/*******/
		/* executed once */
{
	Ch_1_Glob = 'A';
	Bool_Glob = false;
} /* Proc_5 */


/* Procedure for the assignment of structures,          */
/* if the C compiler doesn't support this feature       */
#ifdef  NOSTRUCTASSIGN
memcpy (d, s, l)
		register char   *d;
		register char   *s;
		register int    l;
{
	while (l--) *d++ = *s++;
}
#endif


