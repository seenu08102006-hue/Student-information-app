// Retire any previously deployed assistant endpoint during Phase 1.
Deno.serve(req=>{
 const status=req.method!=="POST"?405:!req.headers.get("Authorization")?.startsWith("Bearer ")?401:410;
 return Response.json({message:"This service is not available."},{status,headers:{"Cache-Control":"no-store"}});
});
