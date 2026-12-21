import {signAssertion} from "./crypto.ts";
import {BillingError,dict,packages,product,validToken} from "./subscription_state.ts";
export const env=(key:string)=>Deno.env.get(key)??"";
export function packageName(){
 const mode=env("PLAY_ENVIRONMENT");
 if(mode!=="staging"&&mode!=="production")throw new BillingError(503,"Billing not configured.");
 return packages[mode];
}
let cached:{token:string,expires:number}|undefined;
async function accessToken(){
 if(cached&&cached.expires>Date.now()+60000)return cached.token;
 const c=dict(JSON.parse(env("PLAY_SERVICE_ACCOUNT_JSON")||"{}"));
 if(typeof c.client_email!=="string"||typeof c.private_key!=="string")throw new BillingError(503,"Billing not configured.");
 const now=Math.floor(Date.now()/1000),url="https://oauth2.googleapis.com/token";
 const assertion=await signAssertion(c.private_key,{iss:c.client_email,scope:"https://www.googleapis.com/auth/androidpublisher",aud:url,iat:now,exp:now+3600});
 const res=await fetch(url,{method:"POST",body:new URLSearchParams({grant_type:"urn:ietf:params:oauth:grant-type:jwt-bearer",assertion}),signal:AbortSignal.timeout(9000)});
 const data=dict(await res.json());
 if(!res.ok||typeof data.access_token!=="string")throw new BillingError(503,"Google Play verification unavailable.");
 cached={token:data.access_token,expires:Date.now()+Math.min(Number(data.expires_in)||300,3600)*1000};
 return cached.token;
}
async function call(path:string,method="GET"){
 const res=await fetch("https://androidpublisher.googleapis.com/androidpublisher/v3/applications/"+packageName()+path,{method,headers:{Authorization:"Bearer "+await accessToken(),"Content-Type":"application/json"},body:method==="POST"?"{}":undefined,signal:AbortSignal.timeout(10000)});
 if(res.status===404||res.status===400||res.status===410)throw new BillingError(422,"Google Play could not verify this purchase.");
 if(!res.ok)throw new BillingError(503,"Google Play verification unavailable. Retry later.");
 return method==="GET"?await res.json():null;
}
export function getPurchase(token:string){
 if(!validToken(token))throw new BillingError(400,"Invalid purchase token.");
 return call("/purchases/subscriptionsv2/tokens/"+encodeURIComponent(token));
}
export function acknowledge(token:string){
 return call("/purchases/subscriptions/"+product+"/tokens/"+encodeURIComponent(token)+":acknowledge","POST");
}
