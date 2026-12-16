#include "KPSExportLibrary.h"
#include "Modules/ModuleManager.h"
#include "UObject/UnrealType.h"

IMPLEMENT_MODULE(FDefaultModuleImpl, KPSExportTools)

static void AppendLine(FString& Out, const FString& Name, const FString& Value)
{
	Out += Name;
	Out += TEXT("\t");
	Out += Value.Replace(TEXT("\n"), TEXT("\\n")).Replace(TEXT("\r"), TEXT(""));
	Out += TEXT("\n");
}

FString UKPSExportLibrary::ExportObjectProperties(UObject* Object, bool bOnlyNonDefault)
{
	FString Out;
	if (!Object)
	{
		return Out;
	}
	const UObject* Defaults = Object->GetArchetype();
	for (TFieldIterator<FProperty> It(Object->GetClass()); It; ++It)
	{
		FProperty* Prop = *It;
		if (Prop->HasAnyPropertyFlags(CPF_Transient | CPF_DuplicateTransient))
		{
			continue;
		}
		const void* Value = Prop->ContainerPtrToValuePtr<void>(Object);
		const void* DefaultValue = Defaults ? Prop->ContainerPtrToValuePtr<void>(Defaults) : nullptr;
		if (bOnlyNonDefault && DefaultValue && Prop->Identical(Value, DefaultValue, PPF_None))
		{
			continue;
		}
		FString Text;
		Prop->ExportTextItem_Direct(Text, Value, nullptr, Object, PPF_None);
		AppendLine(Out, Prop->GetName(), Text);
	}
	return Out;
}

FString UKPSExportLibrary::ExportPropertyText(UObject* Object, FName PropertyName)
{
	if (!Object)
	{
		return FString();
	}
	FProperty* Prop = Object->GetClass()->FindPropertyByName(PropertyName);
	if (!Prop)
	{
		return FString();
	}
	FString Text;
	Prop->ExportTextItem_Direct(Text, Prop->ContainerPtrToValuePtr<void>(Object), nullptr, Object, PPF_None);
	return Text;
}

FString UKPSExportLibrary::ExportStructMembers(UObject* Object, FName StructPropertyName)
{
	FString Out;
	if (!Object)
	{
		return Out;
	}
	FStructProperty* StructProp = CastField<FStructProperty>(Object->GetClass()->FindPropertyByName(StructPropertyName));
	if (!StructProp)
	{
		return Out;
	}
	const void* StructPtr = StructProp->ContainerPtrToValuePtr<void>(Object);
	for (TFieldIterator<FProperty> It(StructProp->Struct); It; ++It)
	{
		FProperty* Prop = *It;
		FString Text;
		Prop->ExportTextItem_Direct(Text, Prop->ContainerPtrToValuePtr<void>(StructPtr), nullptr, Object, PPF_None);
		AppendLine(Out, Prop->GetName(), Text);
	}
	return Out;
}
